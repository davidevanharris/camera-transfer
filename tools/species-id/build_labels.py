#!/usr/bin/env python3
"""Builds the species label list and text-embedding matrix for the offline species identifier.

Source (official, nothing recomputed): the BioCLIP 2 text embeddings published with TreeOfLife-200M
(embeddings/txt_emb_bioclip-2.npy + .json). Row i of the matrix belongs to entry i of the JSON, which is
[[kingdom, phylum, class, order, family, genus, species], common_name]. We only SLICE rows, so the text
side is exactly what the model authors used. The app never runs the text encoder.

Outputs, for the chosen list (--list):
  species_labels.tsv      one line per row: 7 ranks + common name (tab separated; rank 'species' is the full binomial)
  species_embeddings.f16  row-major float16, N x D, each row unit length
  species_meta.json      {count, dim, list, source, logitScale (filled by convert.py)}
and prints a size table for ALL candidate lists (fp16 and int8+scale).

Common names: the first English-looking name in the source (the source keeps the first English name,
or the first name in any language when there is none). Names with non-ASCII letters are dropped
(treated as non-English): the app then shows the Latin name.

Usage: python build_labels.py --out OUT_DIR --list animals_core [--limit-print 5]
"""
import argparse
import json
import os
import sys

import numpy as np

REPO = "imageomics/TreeOfLife-200M"
EMB = "embeddings/txt_emb_bioclip-2.npy"
NAMES = "embeddings/txt_emb_bioclip-2.json"
RANKS = ["kingdom", "phylum", "class", "order", "family", "genus", "species"]

# Reptiles are not one class in this taxonomy (a GBIF-style backbone): lizards and snakes sit under the class
# Squamata, turtles under Testudines, crocodilians under Crocodylia. Filtering on "Reptilia" alone dropped most
# reptiles (measured: an iguana, a basilisk, a sea turtle and a garter snake all failed against that list).
REPTILE_NAMES = ("Reptilia", "Squamata", "Testudines", "Crocodylia", "Sphenodontia", "Rhynchocephalia")


def is_vertebrate(r):
    """Birds, mammals, amphibians and every reptile group (r is the 7-tuple of rank names)."""
    return r[2] in ("Aves", "Mammalia", "Amphibia") + REPTILE_NAMES or r[3] in REPTILE_NAMES


def binomial(r):
    """The source stores the species rank as the epithet only ("sulfuratus"): return the full binomial."""
    sp = r[6]
    return sp if (not sp or " " in sp) else f"{r[5]} {sp}"


# Candidate lists: name -> predicate on the rank tuple (and optional 'mode').
LISTS = {
    "birds": {"filter": lambda r: r[2] == "Aves"},
    "birds_mammals_reptiles_amphibians": {"filter": is_vertebrate},
    "animals_core": {  # the above + butterflies/moths and dragonflies
        "filter": lambda r: is_vertebrate(r) or (r[2] == "Insecta" and r[3] in ("Lepidoptera", "Odonata"))},
    "butterflies_dragonflies": {
        "filter": lambda r: r[2] == "Insecta" and r[3] in ("Lepidoptera", "Odonata")},
    "plants_species": {"filter": lambda r: r[0] == "Plantae" and r[1] == "Tracheophyta"},
    # One row per genus: the normalised mean of its species rows (no text encoder needed). A proposal:
    # its accuracy against real species rows is UNMEASURED.
    "plants_genus_centroids": {"filter": lambda r: r[0] == "Plantae" and r[1] == "Tracheophyta",
                                "mode": "genus_centroid"},
}


def ascii_name(name):
    return bool(name) and all(ord(c) < 128 for c in name)


def clean_common(name):
    name = (name or "").strip()
    return name if ascii_name(name) and "\t" not in name else ""


def human(n):
    return f"{n / 1e6:.1f} MB"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--list", default="animals_core", choices=sorted(LISTS))
    ap.add_argument("--cache", default=os.path.expanduser("~/.cache/species-id"))
    ap.add_argument("--limit-print", type=int, default=5)
    args = ap.parse_args()

    from huggingface_hub import hf_hub_download
    os.makedirs(args.out, exist_ok=True)
    names_path = hf_hub_download(REPO, NAMES, repo_type="dataset", local_dir=args.cache)
    emb_path = hf_hub_download(REPO, EMB, repo_type="dataset", local_dir=args.cache)
    names = json.load(open(names_path))
    emb = np.load(emb_path, mmap_mode="r")
    print(f"source rows: {len(names)}; matrix shape {emb.shape} dtype {emb.dtype}")
    if emb.ndim == 2 and emb.shape[0] != len(names) and emb.shape[1] == len(names):
        # The published matrix is stored one column per taxon (dim x rows).
        print("matrix is stored one column per taxon: reading it transposed")
        emb = emb.T
    if emb.shape[0] != len(names):
        sys.exit("row count differs from the name list: refusing to guess a mapping")
    dim = emb.shape[1]

    ranks = [tuple(n[0]) for n in names]
    bad = sum(1 for r in ranks if len(r) != 7)
    print(f"rows whose rank list is not 7 long: {bad}")

    print("\nCandidate lists (count, fp16 size, int8 size incl. one fp16 scale per row, distinct families/genera):")
    selected = {}
    for key, spec in LISTS.items():
        idx = [i for i, r in enumerate(ranks) if len(r) == 7 and r[5] and r[6] and spec["filter"](r)]
        selected[key] = idx
        if spec.get("mode") == "genus_centroid":
            n = len({ranks[i][:6] for i in idx})
        else:
            n = len(idx)
        fams = len({ranks[i][:5] for i in idx})
        gen = len({ranks[i][:6] for i in idx})
        print(f"  {key:38s} rows={n:8d} fp16={human(n * dim * 2):>10s} int8={human(n * (dim + 2)):>10s} "
              f"families={fams} genera={gen}")
    by_class = {}
    for r in ranks:
        if len(r) == 7:
            by_class[r[2]] = by_class.get(r[2], 0) + 1
    print("  largest classes in the source:", sorted(by_class.items(), key=lambda kv: -kv[1])[:8])

    spec = LISTS[args.list]
    idx = selected[args.list]
    if spec.get("mode") == "genus_centroid":
        groups = {}
        for i in idx:
            groups.setdefault(ranks[i][:6], []).append(i)
        rows = []
        for key in sorted(groups):
            sub = np.asarray(emb[sorted(groups[key])], dtype=np.float32)
            sub /= np.linalg.norm(sub, axis=1, keepdims=True) + 1e-12
            c = sub.mean(axis=0)
            c /= np.linalg.norm(c) + 1e-12
            rows.append(c)
        matrix = np.stack(rows)
        label_rows = [(k + ("",), "") for k in sorted(groups)]
    else:
        idx = sorted(idx)
        matrix = np.asarray(emb[idx], dtype=np.float32)
        matrix /= np.linalg.norm(matrix, axis=1, keepdims=True) + 1e-12
        label_rows = [(ranks[i][:6] + (binomial(ranks[i]),), clean_common(names[i][1] if len(names[i]) > 1 else "")) for i in idx]

    with open(os.path.join(args.out, "species_labels.tsv"), "w", encoding="utf-8") as f:
        for r, common in label_rows:
            f.write("\t".join(list(r) + [common]) + "\n")
    matrix.astype("<f2").tofile(os.path.join(args.out, "species_embeddings.f16"))
    meta = {"count": int(matrix.shape[0]), "dim": int(matrix.shape[1]), "list": args.list,
            "source": "TreeOfLife-200M embeddings/txt_emb_bioclip-2 (sliced)", "logitScale": None}
    json.dump(meta, open(os.path.join(args.out, "species_meta.json"), "w"))
    with_common = sum(1 for _, c in label_rows if c)
    print(f"\nwrote list '{args.list}': {matrix.shape[0]} rows, {with_common} with an English-looking common name")
    for r, c in label_rows[: args.limit_print]:
        print("  sample:", r[4], r[5], r[6], "|", c or "(no common name)")
    for f in ("species_labels.tsv", "species_embeddings.f16", "species_meta.json"):
        print(f"  {f}: {human(os.path.getsize(os.path.join(args.out, f)))}")


if __name__ == "__main__":
    main()
