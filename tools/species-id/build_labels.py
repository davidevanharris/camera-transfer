#!/usr/bin/env python3
"""Builds the two label lists and their text-embedding matrices for the offline species identifier.

Source (official, nothing recomputed): the BioCLIP 2 text embeddings published with TreeOfLife-200M
(embeddings/txt_emb_bioclip-2.npy + .json), read at the PINNED revision and checked against a pinned SHA-256
(pins.py). Row i of the matrix belongs to entry i of the JSON, which is
[[kingdom, phylum, class, order, family, genus, species], common_name]. We only SLICE rows (and average them
for the plant genus centroids), so the text side is exactly what the model authors used. The app never runs
the text encoder.

Two matrices, because they are consulted separately (see docs/SPECIES-ID.md):
  animals  = vertebrates (birds, mammals, every reptile group, amphibians) at species level
             + butterflies_dragonflies_strict (Odonata + the butterfly families, not moths) at species level
  plants   = plants_genus_centroids: one row per vascular-plant genus, the normalised mean of its species rows
Each is stored as int8 with one float16 scale per row (value = int8 * scale):
  species_<list>_labels.tsv        one line per row: 7 ranks + common name (tab separated; a genus row has an empty species)
  species_<list>_embeddings.i8     N*D int8 bytes (row-major), then N float16 scales (little endian)
and one species_meta.json for both (counts, dim, file names; logitScale is filled in by build_model.py).
Every output is a pure function of the pinned inputs and this script: running it twice gives identical files.

Usage: python build_labels.py --out OUT_DIR [--cache DIR] [--limit-print 3]
"""
import argparse
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import pins  # noqa: E402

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


def ascii_name(name):
    return bool(name) and all(ord(c) < 128 for c in name)


def clean_common(name):
    name = (name or "").strip()
    return name if ascii_name(name) and "\t" not in name else ""



BUTTERFLY_FAMILIES = {"Papilionidae", "Pieridae", "Nymphalidae", "Lycaenidae", "Riodinidae", "Hesperiidae", "Hedylidae"}


def is_strict_insect(r):
    """Dragonflies and damselflies plus true butterflies (not moths: too many look-alike species for one list)."""
    return r[2] == "Insecta" and (r[3] == "Odonata" or (r[3] == "Lepidoptera" and r[4] in BUTTERFLY_FAMILIES))


def human(n):
    return f"{n / 1e6:.1f} MB"


def quantize_int8(matrix):
    """Per-row symmetric int8: scale = max|row| / 127 stored as float16; returns (q int8 N x D, scales float16 N)."""
    scales = (np.abs(matrix).max(axis=1) / 127.0).astype(np.float16)
    safe = np.where(scales == 0, np.float16(1), scales).astype(np.float32)
    q = np.clip(np.rint(matrix / safe[:, None]), -127, 127).astype(np.int8)
    return q, scales


def write_list(out, name, matrix, label_rows, finest):
    q, scales = quantize_int8(matrix)
    deq = q.astype(np.float32) * scales.astype(np.float32)[:, None]
    cos = (deq * matrix).sum(axis=1) / (np.linalg.norm(deq, axis=1) * np.linalg.norm(matrix, axis=1) + 1e-12)
    labels_name = f"species_{name}_labels.tsv"
    matrix_name = f"species_{name}_embeddings.i8"
    with open(os.path.join(out, labels_name), "w", encoding="utf-8", newline="\n") as f:
        for ranks, common in label_rows:
            f.write("\t".join(list(ranks) + [common]) + "\n")
    with open(os.path.join(out, matrix_name), "wb") as f:
        f.write(q.tobytes())
        f.write(scales.astype("<f2").tobytes())
    print(f"  list '{name}': {matrix.shape[0]} rows, int8 file {human(os.path.getsize(os.path.join(out, matrix_name)))}, "
          f"labels {human(os.path.getsize(os.path.join(out, labels_name)))}; "
          f"int8 round trip cosine min {cos.min():.5f} mean {cos.mean():.5f}; "
          f"{sum(1 for _, c in label_rows if c)} rows with an English-looking common name")
    return {"count": int(matrix.shape[0]), "labels": labels_name, "matrix": matrix_name, "finestRank": finest}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--cache", default=os.path.expanduser("~/.cache/species-id"))
    ap.add_argument("--limit-print", type=int, default=3)
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)

    files = pins.fetch_embeddings(args.cache)
    names = json.load(open(files["embeddings/txt_emb_bioclip-2.json"]))
    emb = np.load(files["embeddings/txt_emb_bioclip-2.npy"], mmap_mode="r")
    print(f"source rows: {len(names)}; matrix shape {emb.shape} dtype {emb.dtype}")
    if emb.ndim == 2 and emb.shape[0] != len(names) and emb.shape[1] == len(names):
        print("matrix is stored one column per taxon: reading it transposed")
        emb = emb.T
    if emb.shape[0] != len(names):
        sys.exit("row count differs from the name list: refusing to guess a mapping")
    dim = int(emb.shape[1])

    ranks = [tuple(n[0]) for n in names]
    ranks = [r[:6] + (binomial(r),) if len(r) == 7 else r for r in ranks]
    ok = [i for i, r in enumerate(ranks) if len(r) == 7 and r[5] and r[6]]
    vert = sorted(i for i in ok if is_vertebrate(ranks[i]))
    strict = sorted(i for i in ok if is_strict_insect(ranks[i]))
    animal_idx = vert + strict
    plant_idx = [i for i in ok if ranks[i][0] == "Plantae" and ranks[i][1] == "Tracheophyta"]
    print(f"vertebrates {len(vert)} rows; butterflies_dragonflies_strict {len(strict)} rows; plant species rows {len(plant_idx)}")

    animals = np.asarray(emb[animal_idx], dtype=np.float32)
    animals /= np.linalg.norm(animals, axis=1, keepdims=True) + 1e-12
    animal_labels = [(ranks[i][:6] + (ranks[i][6],), clean_common(names[i][1] if len(names[i]) > 1 else "")) for i in animal_idx]

    groups = {}
    for i in plant_idx:
        groups.setdefault(ranks[i][:6], []).append(i)
    cents = []
    keys = sorted(groups)
    for key in keys:
        sub = np.asarray(emb[sorted(groups[key])], dtype=np.float32)
        sub /= np.linalg.norm(sub, axis=1, keepdims=True) + 1e-12
        c = sub.mean(axis=0)
        cents.append(c / (np.linalg.norm(c) + 1e-12))
    plants = np.stack(cents).astype(np.float32)
    plant_labels = [(k + ("",), "") for k in keys]

    print("\nwriting (int8 + one float16 scale per row):")
    meta = {
        "format": "species-v2",
        "modelTag": pins.MODEL_TAG,
        "dim": dim,
        "logitScale": None,
        "source": "TreeOfLife-200M text embeddings for BioCLIP 2, sliced",
        "sourceRevision": pins.DATA_REVISION,
        "lists": {
            "animals": write_list(args.out, "animals", animals, animal_labels, "species"),
            "plants": write_list(args.out, "plants", plants, plant_labels, "genus"),
        },
    }
    meta["lists"]["animals"]["parts"] = {"vertebrates": len(vert), "butterflies_dragonflies_strict": len(strict)}
    with open(os.path.join(args.out, "species_meta.json"), "w", encoding="utf-8", newline="\n") as f:
        json.dump(meta, f, indent=2, sort_keys=True)
        f.write("\n")
    for r, c in animal_labels[: args.limit_print]:
        print("  sample animal:", r[4], r[5], r[6], "|", c or "(no common name)")
    for r, c in plant_labels[: args.limit_print]:
        print("  sample plant genus:", r[4], r[5])
    total = animals.shape[0] + plants.shape[0]
    print(f"\ncombined rows {total}; combined int8 {human(total * (dim + 2))}")


if __name__ == "__main__":
    main()
