#!/usr/bin/env python3
"""Compares two output folders file by file (recursively, including the files inside the .mlpackage) and PRINTS
the SHA-256 of every file in both. For a file that differs it prints the first differing byte and the sizes, so
the cause can be read from the log. Exit code 0 when everything is identical, 1 otherwise.

Usage: python determinism_report.py RUN1_DIR RUN2_DIR [--skip NAME ...]
"""
import hashlib
import os
import sys


def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 22), b""):
            h.update(block)
    return h.hexdigest()


def files(root):
    out = {}
    for dirpath, _, names in os.walk(root):
        for n in names:
            full = os.path.join(dirpath, n)
            out[os.path.relpath(full, root).replace(os.sep, "/")] = full
    return out


def first_difference(a, b):
    with open(a, "rb") as fa, open(b, "rb") as fb:
        offset = 0
        while True:
            x, y = fa.read(1 << 20), fb.read(1 << 20)
            if x != y:
                for i in range(min(len(x), len(y))):
                    if x[i] != y[i]:
                        return offset + i, x[max(0, i - 24):i + 24], y[max(0, i - 24):i + 24]
                return offset + min(len(x), len(y)), x[:24], y[:24]
            if not x:
                return None
            offset += len(x)


def main():
    a, b = sys.argv[1], sys.argv[2]
    skip = set(sys.argv[4:]) if len(sys.argv) > 3 and sys.argv[3] == "--skip" else set()
    fa, fb = files(a), files(b)
    different = []
    print(f"{'sha256 (run 1)':64s}  {'sha256 (run 2)':64s}  bytes  file")
    for name in sorted(set(fa) | set(fb)):
        if name in skip or any(name.startswith(s + "/") for s in skip):
            continue
        if name not in fa or name not in fb:
            print(f"{'-' * 64}  {'-' * 64}  -  {name}  ONLY IN {'RUN 2' if name not in fa else 'RUN 1'}")
            different.append(name)
            continue
        ha, hb = sha(fa[name]), sha(fb[name])
        same = ha == hb
        print(f"{ha}  {hb}  {os.path.getsize(fa[name])}  {name}  {'identical' if same else 'DIFFERENT'}")
        if not same:
            different.append(name)
            diff = first_difference(fa[name], fb[name])
            print(f"    sizes {os.path.getsize(fa[name])} / {os.path.getsize(fb[name])}; first differing byte: {diff[0] if diff else '?'}")
            if diff:
                print(f"    run 1 around it: {diff[1]!r}\n    run 2 around it: {diff[2]!r}")
    total = len(set(fa) | set(fb)) - len(skip)
    if different:
        print(f"\nRESULT: {len(different)} of {total} files differ: {different}")
        return 1
    print(f"\nRESULT: all {total} files are byte-identical between the two runs")
    return 0


if __name__ == "__main__":
    sys.exit(main())
