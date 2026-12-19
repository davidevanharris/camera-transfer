#!/usr/bin/env python3
"""Deterministic single-file container for a Core ML package ("CTPACK01").

Why: a .mlpackage in the app target is compiled by Xcode at build time, and the compiled output can differ
between Xcode versions, which would make every TestFlight build carry a "new" 300 MB model. A plain file in the
bundle is copied byte for byte, so it stays identical from build to build. The app unpacks it once on the
device, compiles it once (MLModel.compileModel) and keeps the compiled copy in Application Support, keyed by
the pack's id (see CameraTransfer/Core/Species/SpeciesPack.swift, which reads the same format).

Layout (all integers little endian):
  8 bytes   magic  "CTPACK01"
  8 bytes   length H of the header
  H bytes   header: UTF-8 JSON with sorted keys, no spaces: {"entries":[{"path","sha256","size"},...],"id":"..."}
  rest      the files' bytes, concatenated in the order of "entries"
Entries are sorted by path; paths are relative, use "/", and never contain ".." . "id" is the SHA-256 of
the lines "path<TAB>size<TAB>sha256<LF>" of all entries: it changes when and only when a file's content or name does.
Nothing in the container depends on time, user, machine or file permissions.

Usage:  python pack.py pack  PACKAGE_DIR OUT_FILE
        python pack.py check PACK_FILE          (reads the pack back and verifies every file)
        python pack.py unpack PACK_FILE OUT_DIR
"""
import hashlib
import json
import os
import struct
import sys

MAGIC = b"CTPACK01"


def _entries(root):
    out = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(filenames):
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, root).replace(os.sep, "/")
            out.append(rel)
    return sorted(out)


def _sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 22), b""):
            h.update(block)
    return h.hexdigest()


def pack_id(entries):
    text = "".join(f"{e['path']}\t{e['size']}\t{e['sha256']}\n" for e in entries)
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def pack(root, out_file):
    entries = [{"path": rel, "sha256": _sha(os.path.join(root, rel)), "size": os.path.getsize(os.path.join(root, rel))}
               for rel in _entries(root)]
    header = json.dumps({"entries": entries, "id": pack_id(entries)}, sort_keys=True, separators=(",", ":")).encode("utf-8")
    with open(out_file, "wb") as out:
        out.write(MAGIC)
        out.write(struct.pack("<Q", len(header)))
        out.write(header)
        for e in entries:
            with open(os.path.join(root, e["path"]), "rb") as f:
                for block in iter(lambda: f.read(1 << 22), b""):
                    out.write(block)
    return json.loads(header)


def read_header(path):
    with open(path, "rb") as f:
        if f.read(8) != MAGIC:
            raise ValueError("not a CTPACK01 file")
        (length,) = struct.unpack("<Q", f.read(8))
        header = json.loads(f.read(length))
        return header, 16 + length


def unpack(path, out_dir, verify=True):
    header, offset = read_header(path)
    if pack_id(header["entries"]) != header["id"]:
        raise ValueError("pack id does not match its entries")
    with open(path, "rb") as f:
        f.seek(offset)
        for e in header["entries"]:
            if e["path"].startswith("/") or ".." in e["path"].split("/"):
                raise ValueError("unsafe path " + e["path"])
            dest = os.path.join(out_dir, *e["path"].split("/"))
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            h = hashlib.sha256()
            left = e["size"]
            with open(dest, "wb") as out:
                while left:
                    block = f.read(min(left, 1 << 22))
                    if not block:
                        raise ValueError("pack is truncated")
                    h.update(block)
                    out.write(block)
                    left -= len(block)
            if verify and h.hexdigest() != e["sha256"]:
                raise ValueError("checksum mismatch in " + e["path"])
    return header


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "pack" and len(sys.argv) == 4:
        h = pack(sys.argv[2], sys.argv[3])
        print(f"packed {len(h['entries'])} files, id {h['id']}, {os.path.getsize(sys.argv[3]) / 1e6:.1f} MB")
    elif cmd == "check" and len(sys.argv) == 3:
        import tempfile
        with tempfile.TemporaryDirectory() as tmp:
            h = unpack(sys.argv[2], tmp)
        print(f"ok: {len(h['entries'])} files verified, id {h['id']}")
    elif cmd == "unpack" and len(sys.argv) == 4:
        h = unpack(sys.argv[2], sys.argv[3])
        print(f"unpacked {len(h['entries'])} files")
    else:
        sys.exit(__doc__)
