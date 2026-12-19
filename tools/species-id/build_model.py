#!/usr/bin/env python3
"""BioCLIP 2 image encoder -> ONE int8 Core ML package -> one deterministic pack file. Linux-safe, no network
except the pinned downloads (pins.py). Nothing is uploaded or committed.

Outputs in --out:
  BioCLIP2Image-int8.mlpackage/     the converted model (manifest identifiers made deterministic, see normalise_manifest)
  species_model.pack                the same files in one container (pack.py): THIS is what the app bundles
  model_info.json                   sizes and hashes (also printed)
And, when --labels is given, the logit scale is written into <labels>/species_meta.json.

Determinism: pinned revisions and hashes (pins.py), pinned tool versions (requirements.txt), fixed seeds, one
fixed example input, PYTHONHASHSEED=0 (set by the workflow: coremltools passes iterate sets), and a rewrite of the
one thing coremltools makes random (the UUID keys of Manifest.json). determinism_report.py compares two runs.

Usage: PYTHONHASHSEED=0 python build_model.py --out OUT_DIR [--labels LABEL_DIR]
"""
import argparse
import json
import os
import shutil
import sys
import tempfile
import time
import uuid

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pack  # noqa: E402
import pins  # noqa: E402

SIZE = 224
NAMESPACE = uuid.UUID("5d2a7a54-0c1e-4c52-9d7e-2f0d4b8f6a11")  # fixed, only used to derive manifest identifiers


def normalise_manifest(package_dir):
    """coremltools writes Manifest.json with random UUID keys. The weights and the model file refer to their
    files by path, not by these keys, so they can be replaced by a function of the path."""
    path = os.path.join(package_dir, "Manifest.json")
    manifest = json.load(open(path))
    entries = manifest.get("itemInfoEntries", {})
    mapping = {old: str(uuid.uuid5(NAMESPACE, info["path"])).upper() for old, info in entries.items()}
    manifest["itemInfoEntries"] = {mapping[old]: info for old, info in entries.items()}
    if manifest.get("rootModelIdentifier") in mapping:
        manifest["rootModelIdentifier"] = mapping[manifest["rootModelIdentifier"]]
    with open(path, "w", newline="\n") as f:
        json.dump(manifest, f, indent=2, sort_keys=True)
        f.write("\n")
    return len(entries)


def normalise_model_proto(package_dir):
    """The serialised model file lists protobuf map entries in an order that changes from one process to the next
    (measured: the same tiny program converted in separate processes gave different bytes with identical content).
    Writing it again with deterministic map ordering removes that."""
    from coremltools.proto import Model_pb2
    path = os.path.join(package_dir, "Data", "com.apple.CoreML", "model.mlmodel")
    spec = Model_pb2.Model()
    with open(path, "rb") as f:
        spec.ParseFromString(f.read())
    data = spec.SerializeToString(deterministic=True)
    with open(path, "wb") as f:
        f.write(data)
    return len(data)


def dir_size(path):
    return sum(os.path.getsize(os.path.join(r, f)) for r, _, fs in os.walk(path) for f in fs)


def load_model(cache):
    """The pinned BioCLIP 2 weights through open_clip, without letting open_clip choose a revision."""
    import open_clip
    files = pins.fetch_model(cache)
    config = json.load(open(files["open_clip_config.json"]))
    cfg_dir = tempfile.mkdtemp(prefix="bioclip2cfg_")
    with open(os.path.join(cfg_dir, "bioclip2_pinned.json"), "w") as f:
        json.dump(config["model_cfg"], f)
    open_clip.add_model_config(cfg_dir)
    model = open_clip.create_model("bioclip2_pinned", pretrained=files["open_clip_model.safetensors"])
    model.eval()
    return model, config["preprocess_cfg"]["mean"], config["preprocess_cfg"]["std"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--labels", help="directory written by build_labels.py (its species_meta.json gets the logit scale)")
    ap.add_argument("--cache", default=os.path.expanduser("~/.cache/species-id"))
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    import torch
    import coremltools as ct
    import coremltools.optimize.coreml as cto
    import open_clip
    from convert import Encoder  # the wrapper measured earlier: RGB 0..255 in, unit-length embedding out
    torch.manual_seed(0)
    np.random.seed(0)
    torch.use_deterministic_algorithms(True, warn_only=True)
    print("versions: torch", torch.__version__, "open_clip", open_clip.__version__, "coremltools", ct.__version__,
          "numpy", np.__version__, "python", sys.version.split()[0], "PYTHONHASHSEED", os.environ.get("PYTHONHASHSEED"))

    model, mean, std = load_model(args.cache)
    logit_scale = float(model.logit_scale.exp())
    print(f"logit scale exp = {logit_scale!r}; mean {mean} std {std}")
    enc = Encoder(model, mean, std).eval()
    example = torch.rand(1, 3, SIZE, SIZE, generator=torch.Generator().manual_seed(0)) * 255
    with torch.no_grad():
        torch.backends.mha.set_fastpath_enabled(False)
        traced = torch.jit.trace(enc, example, strict=False)
    t0 = time.time()
    ml = ct.convert(traced, inputs=[ct.ImageType(name="image", shape=(1, 3, SIZE, SIZE), color_layout=ct.colorlayout.RGB, scale=1.0)],
                    outputs=[ct.TensorType(name="embedding")], convert_to="mlprogram",
                    minimum_deployment_target=ct.target.iOS17, compute_precision=ct.precision.FLOAT16)
    ml.short_description = "BioCLIP 2 (ViT-L/14) image encoder, unit-length 768-d embedding. MIT licence."
    print(f"converted in {time.time() - t0:.0f} s")
    int8 = cto.linear_quantize_weights(ml, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric")))

    package = os.path.join(args.out, "BioCLIP2Image-int8.mlpackage")
    if os.path.exists(package):
        shutil.rmtree(package)
    int8.save(package)
    n = normalise_manifest(package)
    proto_bytes = normalise_model_proto(package)
    print(f"saved {package}: {dir_size(package) / 1e6:.1f} MB, {n} manifest entries and the {proto_bytes}-byte model file normalised")

    out_pack = os.path.join(args.out, "species_model.pack")
    header = pack.pack(package, out_pack)
    info = {"packId": header["id"], "packBytes": os.path.getsize(out_pack), "files": header["entries"], "logitScale": logit_scale}
    with open(os.path.join(args.out, "model_info.json"), "w", newline="\n") as f:
        json.dump(info, f, indent=2, sort_keys=True)
        f.write("\n")
    print(f"pack: {out_pack} {info['packBytes'] / 1e6:.1f} MB, id {header['id']}, sha256 {pins.sha256_file(out_pack)}")
    pack.unpack(out_pack, tempfile.mkdtemp(prefix="packcheck_"))
    print("pack read back and every file verified")

    if args.labels:
        meta_path = os.path.join(args.labels, "species_meta.json")
        meta = json.load(open(meta_path))
        meta["logitScale"] = logit_scale
        meta["modelPackId"] = header["id"]
        with open(meta_path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(meta, f, indent=2, sort_keys=True)
            f.write("\n")
        print("logit scale and pack id written to", meta_path)


if __name__ == "__main__":
    main()
