"""Pinned inputs of the species-ID build. Everything the converter reads is named here by commit and SHA-256,
so two builds read byte-identical inputs (and a changed upstream file fails the build instead of changing the app).

To move to a newer model or newer embeddings: change the revision AND the hashes in one commit, run the
workflow "Species ID conversion" with `which = deterministic`, and read the hashes it prints.
"""
import hashlib
import os
import sys

MODEL_REPO = "imageomics/bioclip-2"
MODEL_REVISION = "2957b322090f9cb17ae72c71981c7218a28d81e0"  # main on 2026-05-20
MODEL_FILES = {
    "open_clip_config.json": None,  # 534 bytes, covered by the commit hash
    "open_clip_model.safetensors": "b7b2bf6fbc95799e42630e394cf95803892ab447c1a8ab629dbc82fbeaf7dfef",
}

DATA_REPO = "imageomics/TreeOfLife-200M"
DATA_REVISION = "5f2dc493b3dc0e544438a04038ab15faa646b749"  # main on 2026-05-29
DATA_FILES = {
    "embeddings/txt_emb_bioclip-2.npy": "c72442de7b0cb7fcb55ab7ca08099d0f42fbd6769efe16ca64c1daa7a8b87db2",
    "embeddings/txt_emb_bioclip-2.json": "4648928b006f85d83d28e5a27074ca9363465d82e778d708b369c5eaf54b8ef5",
}

# Written into the app's cached results: a different model or list set invalidates them.
MODEL_TAG = "bioclip2-vitl14-int8-v2"


def sha256_file(path, chunk=1 << 22):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            block = f.read(chunk)
            if not block:
                break
            h.update(block)
    return h.hexdigest()


def fetch(repo, repo_type, revision, filename, sha256, cache):
    """Downloads one file at the pinned revision and refuses it when the SHA-256 differs."""
    from huggingface_hub import hf_hub_download
    path = hf_hub_download(repo, filename, repo_type=repo_type, revision=revision, local_dir=os.path.join(cache, repo_type, revision))
    if sha256:
        got = sha256_file(path)
        if got != sha256:
            sys.exit(f"PIN MISMATCH for {repo}@{revision[:10]} {filename}: expected {sha256}, got {got}")
        print(f"  pinned ok: {repo}@{revision[:10]} {filename} sha256 {got[:16]}...")
    else:
        print(f"  pinned by commit: {repo}@{revision[:10]} {filename}")
    return path


def fetch_model(cache):
    return {name: fetch(MODEL_REPO, "model", MODEL_REVISION, name, sha, cache) for name, sha in MODEL_FILES.items()}


def fetch_embeddings(cache):
    return {name: fetch(DATA_REPO, "dataset", DATA_REVISION, name, sha, cache) for name, sha in DATA_FILES.items()}
