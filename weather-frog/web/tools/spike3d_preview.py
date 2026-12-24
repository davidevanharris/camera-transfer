"""Draws a contact sheet of a 3D model from several sides, with no graphics card.

Usage: python spike3d_preview.py <model.obj|glb> <out.png>

Each mesh corner is drawn as a small dot in its own colour, nearest dots on top.
Only used to judge test models made in the cloud.
"""
import sys

import numpy as np
import trimesh
from PIL import Image

SIZE = 360


def rot(axis, deg):
    a = np.radians(deg)
    c, s = np.cos(a), np.sin(a)
    if axis == "x":
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    if axis == "y":
        return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def view(points, colours, matrix):
    p = points @ matrix.T
    img = np.full((SIZE, SIZE, 3), 236, dtype=np.uint8)
    depth = np.full((SIZE, SIZE), -1e9)
    xs = ((p[:, 0] * 0.9 + 1) * 0.5 * (SIZE - 1)).astype(int)
    ys = ((1 - (p[:, 1] * 0.9 + 1) * 0.5) * (SIZE - 1)).astype(int)
    order = np.argsort(p[:, 2])
    for dx in (0, 1):
        for dy in (0, 1):
            x = np.clip(xs[order] + dx, 0, SIZE - 1)
            y = np.clip(ys[order] + dy, 0, SIZE - 1)
            img[y, x] = colours[order]
            depth[y, x] = p[order, 2]
    return img


def main():
    mesh = trimesh.load(sys.argv[1], force="mesh")
    pts = np.asarray(mesh.vertices, dtype=float)
    try:
        cols = np.asarray(mesh.visual.to_color().vertex_colors)[:, :3]
    except Exception:
        cols = np.full((len(pts), 3), 150, dtype=np.uint8)
    # extra dots inside each triangle so the surface looks filled
    faces = np.asarray(mesh.faces)
    mid = pts[faces].mean(axis=1)
    midc = cols[faces].mean(axis=1).astype(np.uint8)
    pts = np.vstack([pts, mid])
    cols = np.vstack([cols, midc])
    pts = pts - (pts.max(0) + pts.min(0)) / 2
    pts = pts / np.abs(pts).max()
    views = [rot("y", d) for d in (0, 45, 90, 135, 180, 270)]
    views += [rot("x", 90), rot("x", -90), rot("z", 90) @ rot("x", 90), rot("z", 90)]
    tiles = [view(pts, cols, m) for m in views]
    sheet = np.vstack([np.hstack(tiles[:5]), np.hstack(tiles[5:])])
    Image.fromarray(sheet).save(sys.argv[2])
    print("corners", len(mesh.vertices), "triangles", len(mesh.faces))


if __name__ == "__main__":
    main()
