#!/usr/bin/env python3
"""Cuts a 3x2 puppet parts sheet into one small atlas per animal and writes the rig table.

usage: slice_parts.py <sheets dir> <out dir> [id ...]
  sheets dir: <id>.png (any size, transparent background, six parts in a 3 x 2 grid)
  out dir:    <id>-parts.webp and rigs.json (rects and sizes, in atlas pixels)
Part order by body plan is in PLAN_PARTS. Parts that are drawn twice (the far-side leg, arm or wing)
get a darker copy in the atlas, because canvas filters are not available everywhere.
"""
import json, os, sys
import numpy as np
from PIL import Image
from scipy import ndimage

PLAN_PARTS = {
    "quad": ["body", "head", "headShut", "extra", "front", "back"],
    "frog": ["body", "bodyShut", "arm", "thigh", "shin", "foot"],
    "bat": ["body", "bodyShut", "wing", "wingFold", "leg", "extra"],
    "bird": ["body", "bodyShut", "wing", "wingFold", "leg", "tail"],
    "snake": ["head", "headShut", "headTongue", "strip", "tailTip", "extra"],
}
DARK = {"quad": ["front", "back"], "frog": ["arm", "thigh", "shin", "foot"], "bat": ["wing"], "bird": ["wing", "leg"], "snake": []}
MAXDIM = 300  # the biggest part is scaled to about this many pixels


def clean_alpha(im):
    a = np.array(im.getchannel("A"), dtype=np.float32)
    # Some sheets come with a faint haze instead of true transparency.
    if (a[:6, :6].mean() > 6) or ((a > 0) & (a < 40)).mean() > 0.2:
        a = np.clip((a - 40) * 255.0 / 180.0, 0, 255)
    a[a < 24] = 0
    im.putalpha(Image.fromarray(a.astype(np.uint8)))
    return im


def parts_of(im):
    """Six part boxes, in reading order. Blobs are assigned to the grid cell holding their centre."""
    W, H = im.size
    a = np.array(im.getchannel("A")) > 40
    lab, n = ndimage.label(ndimage.binary_dilation(a, iterations=6))
    boxes = [None] * 6
    if n == 0:
        return boxes
    areas = ndimage.sum(a, lab, range(1, n + 1))
    objs = ndimage.find_objects(lab)
    cents = ndimage.center_of_mass(a, lab, range(1, n + 1))
    for i in range(n):
        if areas[i] < 0.0006 * W * H:
            continue
        cy, cx = cents[i]
        cell = min(2, int(cx * 3 / W)) + 3 * min(1, int(cy * 2 / H))
        ys, xs = objs[i]
        m = a[ys, xs] & (lab[ys, xs] == i + 1)
        yy, xx = np.where(m)
        b = [xs.start + xx.min(), ys.start + yy.min(), xs.start + xx.max() + 1, ys.start + yy.max() + 1]
        if boxes[cell] is None:
            boxes[cell] = b
        else:
            o = boxes[cell]
            boxes[cell] = [min(o[0], b[0]), min(o[1], b[1]), max(o[2], b[2]), max(o[3], b[3])]
    return boxes


def darker(im, f=0.72):
    r, g, b, a = im.split()
    lut = [int(v * f) for v in range(256)]
    return Image.merge("RGBA", (r.point(lut), g.point(lut), b.point(lut), a))


def build(sheet, plan, out_path):
    im = clean_alpha(Image.open(sheet).convert("RGBA"))
    boxes = parts_of(im)
    names = PLAN_PARTS[plan]
    missing = [names[i] for i, b in enumerate(boxes) if b is None]
    crops = {}
    for name, b in zip(names, boxes):
        if b is not None:
            crops[name] = im.crop(b)
    if not crops:
        return None, missing
    k = MAXDIM / max(max(c.size) for c in crops.values())
    k = min(k, 1.0)
    small = {n: c.resize((max(1, round(c.width * k)), max(1, round(c.height * k))), Image.LANCZOS) for n, c in crops.items()}
    for n in DARK[plan]:
        if n in small:
            small[n + "Far"] = darker(small[n])
    # Simple shelf packing.
    order = sorted(small, key=lambda n: -small[n].height)
    maxw = 700
    x = y = rowh = 0
    place = {}
    for n in order:
        w, h = small[n].size
        if x + w + 2 > maxw:
            x = 0; y += rowh + 2; rowh = 0
        place[n] = (x, y); x += w + 2; rowh = max(rowh, h)
    W = max(place[n][0] + small[n].width for n in place)
    H = y + rowh
    atlas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    rects = {}
    for n in order:
        atlas.paste(small[n], place[n])
        rects[n] = [place[n][0], place[n][1], small[n].width, small[n].height]
    atlas.save(out_path, "WEBP", quality=90, method=4)
    return rects, missing


def main():
    src, out = sys.argv[1], sys.argv[2]
    only = set(sys.argv[3:])
    plans = {r[0]: r for r in json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "plans.json")))}
    os.makedirs(out, exist_ok=True)
    rig_path = os.path.join(out, "rigs.json")
    rigs = json.load(open(rig_path)) if os.path.exists(rig_path) else {}
    for id_, row in plans.items():
        if only and id_ not in only:
            continue
        sheet = os.path.join(src, id_ + ".png")
        if not os.path.exists(sheet):
            continue
        plan = row[2]
        rects, missing = build(sheet, plan, os.path.join(out, id_ + "-parts.webp"))
        if rects is None or [m for m in missing if m != "extra"]:
            print("BAD", id_, "missing", missing)
            rigs.pop(id_, None)
            continue
        rigs[id_] = {"plan": plan, "parts": rects}
        if row[3] == "TAIL":
            rigs[id_]["tail"] = True
        if row[4]:
            rigs[id_]["style"] = row[4]
        print("ok", id_, plan, {n: r[2:] for n, r in rects.items() if not n.endswith("Far")})
    json.dump(rigs, open(rig_path, "w"), indent=0, sort_keys=True)


if __name__ == "__main__":
    main()
