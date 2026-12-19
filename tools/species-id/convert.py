#!/usr/bin/env python3
"""RESEARCH script: BioCLIP 2 image encoder -> Core ML (fp16 and smaller variants), with sanity checks. Linux-safe.
The shipping build is build_model.py (pinned, deterministic, int8 only, packed); this file stays for the size / accuracy
comparisons and still reads the model unpinned from the hub.

What it does (everything is PRINTED; nothing is uploaded or committed):
 1. loads imageomics/bioclip-2 with open_clip, prints the structure facts (embed dim, vision parameters);
 2. wraps encode_image with the input normalisation baked in (input = RGB image 0...255, 224 x 224) and
    L2-normalised output, traces it, converts to an ML Program (iOS 17) at fp16;
 3. makes smaller variants with coremltools.optimize (int8 linear, 6-bit and 4-bit palettes);
 4. prints each .mlpackage size on disk;
 5. checks on public-domain / CC0 test images (looked up and licence-checked on Wikimedia Commons at run time,
    never committed):
      - traced module vs original PyTorch: cosine similarity of the embeddings;
      - fake-quantised copies of the PyTorch weights (int8 / 6 / 4 bit, per output channel) vs the original:
        a SIMULATION of weight-quantisation damage (it is not the Core ML model);
      - Core ML prediction vs PyTorch if coremltools can predict here (it normally cannot on Linux: stated);
      - top-5 species and top-5 families for each image from the label matrix in --labels (if given);
      - single-image CPU inference time of the PyTorch model (a Linux CPU number, NOT an iPhone number);
 6. writes the logit scale into species_meta.json when --labels is given.

Usage: python convert.py --out OUT_DIR [--labels LABEL_DIR] [--skip-variants]
"""
import argparse
import copy
import json
import os
import shutil
import sys
import time

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

MODEL = "hf-hub:imageomics/bioclip-2"
SIZE = 224
QUERIES = [  # (search text on Commons, expected family or genus word for a human sanity check)
    ("Haliaeetus leucocephalus", "Accipitridae"),
    ("Anas platyrhynchos male", "Anatidae"),
    ("Danaus plexippus", "Nymphalidae"),
    ("Vulpes vulpes", "Canidae"),
    ("Rosa canina flower", "Rosaceae"),
]
FREE = ("public domain", "cc0", "pd-", "pd ")


def commons_images(queries, folder):
    import requests
    from PIL import Image
    os.makedirs(folder, exist_ok=True)
    out = []
    headers = {"User-Agent": "species-id-feasibility/0.1 (CI sanity check)"}
    for text, expected in queries:
        try:
            r = requests.get("https://commons.wikimedia.org/w/api.php", headers=headers, timeout=60, params={
                "action": "query", "format": "json", "generator": "search", "gsrnamespace": 6,
                "gsrsearch": f"{text} filetype:bitmap", "gsrlimit": 15, "prop": "imageinfo",
                "iiprop": "url|extmetadata|size", "iiurlwidth": 640})
            pages = list(r.json().get("query", {}).get("pages", {}).values())
        except Exception as exc:  # network or JSON problem: report and go on
            print(f"  [commons] {text}: lookup failed ({exc})")
            continue
        for page in sorted(pages, key=lambda p: p.get("index", 0)):
            info = (page.get("imageinfo") or [{}])[0]
            meta = info.get("extmetadata", {})
            lic = (meta.get("LicenseShortName", {}).get("value", "") or "").lower()
            if not any(lic.startswith(f) or lic == f for f in FREE):
                continue
            url = info.get("thumburl")
            if not url:
                continue
            try:
                data = requests.get(url, headers=headers, timeout=60).content
                path = os.path.join(folder, f"t{len(out)}.jpg")
                open(path, "wb").write(data)
                Image.open(path).convert("RGB")
            except Exception:
                continue
            author = (meta.get("Artist", {}).get("value", "") or "")[:60]
            print(f"  [commons] '{text}' -> {page['title']} | licence: {meta['LicenseShortName']['value']} | author: {author}")
            out.append((path, text, expected))
            break
        else:
            print(f"  [commons] {text}: no public-domain / CC0 image found, skipped")
    return out


class Encoder(nn.Module):
    """RGB 0...255 (1x3x224x224) -> unit-length image embedding."""

    def __init__(self, model, mean, std):
        super().__init__()
        self.model = model
        self.register_buffer("mean", torch.tensor(mean).view(1, 3, 1, 1) * 255.0)
        self.register_buffer("std", torch.tensor(std).view(1, 3, 1, 1) * 255.0)

    def forward(self, x):
        x = (x - self.mean) / self.std
        return F.normalize(self.model.encode_image(x), dim=-1)


def preprocess(path, mean, std):
    """Resize shortest side to 224 (bicubic), centre crop, to 0...255 float tensor (the app must do the same)."""
    from PIL import Image
    img = Image.open(path).convert("RGB")
    w, h = img.size
    s = SIZE / min(w, h)
    img = img.resize((max(SIZE, round(w * s)), max(SIZE, round(h * s))), Image.BICUBIC)
    w, h = img.size
    l, t = (w - SIZE) // 2, (h - SIZE) // 2
    img = img.crop((l, t, l + SIZE, t + SIZE))
    return torch.from_numpy(np.asarray(img, dtype=np.float32)).permute(2, 0, 1).unsqueeze(0).contiguous()


def fake_quant_(module, bits):
    """Per-output-channel symmetric weight quantisation of every Linear / Conv weight, in place."""
    qmax = 2 ** (bits - 1) - 1
    for m in module.modules():
        for name, p in list(m.named_parameters(recurse=False)):
            if name.endswith("weight") and p.dim() >= 2:
                w = p.data
                scale = w.abs().flatten(1).amax(dim=1).clamp_min(1e-8) / qmax
                scale = scale.view(-1, *([1] * (w.dim() - 1)))
                p.data = (w / scale).round().clamp(-qmax, qmax) * scale


def dir_size(path):
    total = 0
    for root, _, files in os.walk(path):
        for f in files:
            total += os.path.getsize(os.path.join(root, f))
    return total


def cos(a, b):
    return float(F.cosine_similarity(a.flatten(), b.flatten(), dim=0))


def topk_report(emb, matrix, tsv, logit_scale, k=5):
    """Top-k species and top-k families (summed species probabilities, as pybioclip does for higher ranks)."""
    probs = torch.softmax(logit_scale * (matrix @ emb.flatten()), dim=0).numpy()
    order = np.argsort(-probs)[:k]
    species = [(tsv[i][6] or tsv[i][5], tsv[i][7], float(probs[i])) for i in order]
    fam = {}
    for p, row in zip(probs, tsv):
        fam[row[4]] = fam.get(row[4], 0.0) + float(p)
    families = sorted(fam.items(), key=lambda kv: -kv[1])[:k]
    return species, families


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--labels", help="directory written by build_labels.py")
    ap.add_argument("--skip-variants", action="store_true")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    import open_clip
    import coremltools as ct
    print("versions: torch", torch.__version__, "open_clip", open_clip.__version__, "coremltools", ct.__version__,
          "numpy", np.__version__)

    model, _, preprocess_val = open_clip.create_model_and_transforms(MODEL)
    model.eval()
    cfg = open_clip.get_model_config("ViT-L-14") or {}
    mean = list(getattr(model.visual, "image_mean", None) or open_clip.OPENAI_DATASET_MEAN)
    std = list(getattr(model.visual, "image_std", None) or open_clip.OPENAI_DATASET_STD)
    vis_params = sum(p.numel() for p in model.visual.parameters())
    all_params = sum(p.numel() for p in model.parameters())
    logit_scale = float(model.logit_scale.exp()) if hasattr(model, "logit_scale") else float("nan")
    print(f"vision-tower parameters: {vis_params / 1e6:.1f} M (whole model {all_params / 1e6:.1f} M)")
    print(f"mean {mean} std {std}; logit scale exp = {logit_scale:.3f}")
    print("visual module type:", type(model.visual).__name__, "| attributes with 'proj':",
          [n for n, _ in model.visual.named_parameters() if "proj" in n])

    enc = Encoder(model, mean, std).eval()
    example = torch.rand(1, 3, SIZE, SIZE) * 255
    with torch.no_grad():
        embed_dim = enc(example).shape[-1]
        # Without this, eval-mode attention traces to one fused op that the Core ML converter has no
        # rule for; with the fast path off it traces to plain matmul/softmax ops.
        torch.backends.mha.set_fastpath_enabled(False)
        traced = torch.jit.trace(enc, example, strict=False)
    print("embedding size:", embed_dim)

    images = commons_images(QUERIES, os.path.join(args.out, "_test_images"))
    tensors = [preprocess(p, mean, std) for p, _, _ in images]
    with torch.no_grad():
        ref = [enc(t) for t in tensors]
        print("\n== traced module vs original (fp32, cosine similarity) ==")
        for (p, text, _), t, r in zip(images, tensors, ref):
            print(f"  {text:28s} cos = {cos(traced(t), r):.6f}")

        print("\n== SIMULATED weight quantisation of the PyTorch model (not Core ML), cosine vs fp32 ==")
        for bits in (8, 6, 4):
            q = copy.deepcopy(enc)
            fake_quant_(q.model.visual, bits)
            vals = [cos(q(t), r) for t, r in zip(tensors, ref)]
            print(f"  {bits}-bit per-channel: min {min(vals):.5f} mean {np.mean(vals):.5f}" if vals else "  (no images)")
            del q

        # fp16 weights, simulated
        try:
            h = copy.deepcopy(enc).half()
            vals = [cos(h(t.half()).float(), r) for t, r in zip(tensors, ref)]
            print(f"  fp16 (torch CPU half): min {min(vals):.5f}" if vals else "  fp16: no images")
            del h
        except Exception as exc:
            print("  fp16 simulation not possible on this CPU build:", str(exc)[:120])

    # Core ML
    inp = ct.ImageType(name="image", shape=(1, 3, SIZE, SIZE), color_layout=ct.colorlayout.RGB, scale=1.0)
    t0 = time.time()
    ml = ct.convert(traced, inputs=[inp], outputs=[ct.TensorType(name="embedding")],
                    convert_to="mlprogram", minimum_deployment_target=ct.target.iOS17,
                    compute_precision=ct.precision.FLOAT16)
    ml.short_description = "BioCLIP 2 (ViT-L/14) image encoder, unit-length 768-d embedding. MIT licence."
    print(f"\nconverted fp16 in {time.time() - t0:.0f} s")
    variants = {"BioCLIP2Image_fp16": ml}
    if not args.skip_variants:
        import coremltools.optimize.coreml as cto
        try:
            variants["BioCLIP2Image_int8"] = cto.linear_quantize_weights(
                ml, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric")))
        except Exception as exc:
            print("int8 variant failed:", str(exc)[:200])
        for bits in (6, 4):
            try:
                variants[f"BioCLIP2Image_pal{bits}"] = cto.palettize_weights(
                    ml, cto.OptimizationConfig(global_config=cto.OpPalettizerConfig(nbits=bits, mode="uniform")))
            except Exception as exc:
                print(f"{bits}-bit palette variant failed:", str(exc)[:200])
    print("\n== .mlpackage sizes on disk ==")
    for name, m in variants.items():
        path = os.path.join(args.out, name + ".mlpackage")
        if os.path.exists(path):
            shutil.rmtree(path)
        m.save(path)
        print(f"  {name:24s} {dir_size(path) / 1e6:8.1f} MB")

    print("\n== Core ML prediction on this machine ==")
    try:
        from PIL import Image
        pil = Image.open(images[0][0]).convert("RGB").resize((SIZE, SIZE))
        out = ml.predict({"image": pil})
        print("  Core ML prediction ran; cos vs torch:", cos(torch.tensor(out["embedding"]), ref[0]))
    except Exception as exc:
        print("  Core ML cannot predict on this Linux runner (expected):", str(exc)[:160])
        print("  => the Core ML numbers must be checked on a Mac / iPhone; only graph-level checks were done here.")

    # label matrix, top-5
    if args.labels:
        meta_path = os.path.join(args.labels, "species_meta.json")
        meta = json.load(open(meta_path))
        meta["logitScale"] = logit_scale
        json.dump(meta, open(meta_path, "w"))
        n, d = meta["count"], meta["dim"]
        matrix = torch.from_numpy(np.fromfile(os.path.join(args.labels, "species_embeddings.f16"), dtype="<f2")
                                  .reshape(n, d).astype(np.float32))
        tsv = [line.rstrip("\n").split("\t") for line in open(os.path.join(args.labels, "species_labels.tsv"), encoding="utf-8")]
        tsv = [r + [""] * (8 - len(r)) for r in tsv]
        print(f"\n== top-5 at species and family rank (label list '{meta['list']}', {n} rows) ==")
        for (p, text, expected), r in zip(images, ref):
            species, families = topk_report(r, matrix, tsv, logit_scale)
            print(f"  image '{text}' (expected family {expected})")
            print("    species :", "; ".join(f"{s} ({c or '-'}) {pr:.2f}" for s, c, pr in species))
            print("    families:", "; ".join(f"{f} {pr:.2f}" for f, pr in families))

    # CPU timing (PyTorch, Linux)
    if tensors:
        torch.set_num_threads(os.cpu_count() or 2)
        with torch.no_grad():
            enc(tensors[0])
            times = []
            for _ in range(3):
                t0 = time.time()
                enc(tensors[0])
                times.append(time.time() - t0)
        print(f"\nPyTorch fp32 single-image CPU time on this runner ({os.cpu_count()} threads): "
              f"{min(times) * 1000:.0f} ms best of 3. This is a Linux CPU number, NOT an iPhone number.")
    shutil.rmtree(os.path.join(args.out, "_test_images"), ignore_errors=True)


if __name__ == "__main__":
    main()
