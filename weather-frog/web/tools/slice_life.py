#!/usr/bin/env python3
"""Cuts lifelike 3x2 puppet parts sheets into one atlas per animal and writes js/data/photorigs.js.

usage: slice_life.py <sheets dir> <app pictures dir> [id ...]
  sheets dir: wf-parts-<id>.png (transparent background, six parts in a 3 x 2 grid; same order as slice_parts.py)
  writes:     <app pictures dir>/photo-<id>-parts.webp and ../js/data/photorigs.js (all sheets found)
Needs only Pillow. The far-side leg, arm or wing gets a darker copy, as in slice_parts.py.
"""
import json, os, sys
from collections import deque
from PIL import Image, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
PLAN_PARTS = {
    "quad": ["body", "head", "headShut", "extra", "front", "back"],
    "frog": ["body", "bodyShut", "arm", "thigh", "shin", "foot"],
    "bat": ["body", "bodyShut", "wing", "wingFold", "leg", "extra"],
    "bird": ["body", "bodyShut", "wing", "wingFold", "leg", "tail"],
    "snake": ["head", "headShut", "headTongue", "strip", "tailTip", "extra"],
}
DARK = {"quad": ["front", "back"], "frog": ["arm", "thigh", "shin", "foot"], "bat": ["wing"], "bird": ["wing", "leg"], "snake": []}
MAXDIM = 300


def clean_alpha(im):
    a = im.getchannel("A").point(lambda v: 0 if v < 24 else v)
    im.putalpha(a)
    return im


def boxes_of(im):
    """Six part boxes in reading order. Blobs go to the grid cell that holds their centre."""
    W, H = im.size
    k = 384 / W
    sw, sh = 384, max(1, round(H * k))
    m = im.getchannel("A").resize((sw, sh), Image.BILINEAR).point(lambda v: 255 if v > 40 else 0)
    grown = m.filter(ImageFilter.MaxFilter(5))
    px, raw = grown.load(), m.load()
    seen = [[False] * sw for _ in range(sh)]
    boxes = [None] * 6
    for y0 in range(sh):
        for x0 in range(sw):
            if seen[y0][x0] or not px[x0, y0]:
                continue
            q = deque([(x0, y0)]); seen[y0][x0] = True
            n = sx = sy = 0; b = [sw, sh, 0, 0]
            while q:
                x, y = q.popleft()
                if raw[x, y]:
                    n += 1; sx += x; sy += y
                    b = [min(b[0], x), min(b[1], y), max(b[2], x + 1), max(b[3], y + 1)]
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    u, v = x + dx, y + dy
                    if 0 <= u < sw and 0 <= v < sh and not seen[v][u] and px[u, v]:
                        seen[v][u] = True; q.append((u, v))
            if n < 0.0006 * sw * sh:
                continue
            cell = min(2, int(sx / n * 3 / sw)) + 3 * min(1, int(sy / n * 2 / sh))
            o = boxes[cell]
            boxes[cell] = b if o is None else [min(o[0], b[0]), min(o[1], b[1]), max(o[2], b[2]), max(o[3], b[3])]
    out = []
    for b in boxes:
        if b is None:
            out.append(None); continue
        box = [max(0, int((b[0] - 1) / k)), max(0, int((b[1] - 1) / k)), min(W, int((b[2] + 1) / k) + 1), min(H, int((b[3] + 1) / k) + 1)]
        tight = im.crop(box).getchannel("A").point(lambda v: 255 if v > 40 else 0).getbbox()
        out.append([box[0] + tight[0], box[1] + tight[1], box[0] + tight[2], box[1] + tight[3]] if tight else None)
    return out


def darker(im, f=0.72):
    r, g, b, a = im.split()
    lut = [int(v * f) for v in range(256)]
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def build(sheet, plan, out_path):
    im = clean_alpha(Image.open(sheet).convert("RGBA"))
    names = PLAN_PARTS[plan]
    boxes = boxes_of(im)
    missing = [names[i] for i, b in enumerate(boxes) if b is None]
    crops = {n: im.crop(b) for n, b in zip(names, boxes) if b is not None}
    if not crops:
        return None, missing
    k = min(1.0, MAXDIM / max(max(c.size) for c in crops.values()))
    small = {n: c.resize((max(1, round(c.width * k)), max(1, round(c.height * k))), Image.LANCZOS) for n, c in crops.items()}
    for n in DARK[plan]:
        if n in small:
            small[n + "Far"] = darker(small[n])
    order = sorted(small, key=lambda n: -small[n].height)
    x = y = rowh = 0
    place = {}
    for n in order:
        w, h = small[n].size
        if x + w + 2 > 700:
            x = 0; y += rowh + 2; rowh = 0
        place[n] = (x, y); x += w + 2; rowh = max(rowh, h)
    atlas = Image.new("RGBA", (max(place[n][0] + small[n].width for n in place), y + rowh), (0, 0, 0, 0))
    rects = {}
    for n in order:
        atlas.paste(small[n], place[n])
        rects[n] = [place[n][0], place[n][1], small[n].width, small[n].height]
    atlas.save(out_path, "WEBP", quality=88, method=4)
    return rects, missing


def main():
    src, out = sys.argv[1], sys.argv[2]
    only = set(sys.argv[3:])
    # The body plan, and whether it has a tail or a special style, are the same as the drawn puppet's.
    text = open(os.path.join(HERE, "..", "js", "data", "rigs.js")).read()
    drawn = json.loads(text[text.index("= ") + 2:].rstrip().rstrip(";"))
    data = os.path.join(HERE, "..", "js", "data", "photorigs.js")
    rigs = {}
    if os.path.exists(data):
        text = open(data).read()
        rigs = json.loads(text[text.index("= ") + 2:].rstrip().rstrip(";"))
    for id_, row in drawn.items():
        sheet = os.path.join(src, "wf-parts-" + id_ + ".png")
        if (only and id_ not in only) or not os.path.exists(sheet):
            continue
        rects, missing = build(sheet, row["plan"], os.path.join(out, "photo-" + id_ + "-parts.webp"))
        if rects is None or [m for m in missing if m != "extra"]:
            print("BAD", id_, "missing", missing); rigs.pop(id_, None); continue
        rigs[id_] = {k: v for k, v in row.items() if k not in ("parts", "cells")}
        rigs[id_]["parts"] = rects
        print("ok", id_, row["plan"], {n: r[2:] for n, r in rects.items() if not n.endswith("Far")})
    open(data, "w").write("// Generated by tools/slice_life.py. Lifelike puppet parts: rects are [x, y, width, height] in photo-<id>-parts.webp.\nexport const PHOTO_RIGS = " + json.dumps(rigs, sort_keys=True, separators=(",", ":")) + ";\n")


if __name__ == "__main__":
    main()
