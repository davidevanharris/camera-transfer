"""Turns a raw animal model into a small rigged model the app can animate.

Usage: python build3d.py <mesh.glb> <id> <plan> <out_dir> [<source picture.png> [<outline.png>]]
       plan: walker, hopper, frog or bat. The source picture is the square picture the model was made
       from; the outline picture is white where that picture shows the animal. With them the animal's
       skin is painted from the picture (see skin3d.py); without them it keeps the model's own colours.

Steps: keep the largest connected piece, work out which way is up / forward and turn the
model into the standard frame, make it lighter (about 12k triangles), fit a skeleton,
give every corner its bone weights, unwrap the mesh and paint its skin picture, and write
these files into <out_dir>:

  <id>.w3d.json       bones, counts, bounding box, the skin picture's name ("texture"), what was detected
  <id>.w3d.bin        the mesh itself (layout below)
  <id>.w3d.webp       the skin picture (a .w3d.jpg if WebP cannot be written); see skin3d.py
  <id>-skin-fit.png   the source picture beside a check of how well the model's outline fits it
  <id>-rig-check.png  side / front / top pictures to judge the rig by eye

Standard frame (right-handed): X = forward (toward the head), Y = up, Z = the animal's
right side. Seen from the default camera (looking along -Z) the animal faces right and
its right flank is toward the viewer. The X extent is 1, the lowest point is y = 0.

Skeletons (L = the animal's left = -Z, R = +Z):
  walker, hopper: 0 pelvis (root), 1 spine, 2 chest, 3 neck, 4 head, then upper / lower / foot
                  for the legs FL, FR, HL, HR (5..16). The legs are found on the mesh itself.
                  A hopper's hind leg is a Z: upper = thigh (hip to knee), lower = shin (knee to
                  hock), foot = hock to toes.
  frog:           0 pelvis (root), 1 spine, 2 head, arms AL, AR (upper, lower, hand: 3..8),
                  hind legs LL, LR (thigh, shin, foot: 9..14). The limbs are found on the mesh
                  (see frog_find; a limb that cannot be found is mirrored from its partner on the
                  other side); only if fewer than two limbs are found are joints placed by fixed shares of the
                  model's box (FROG_BODY, FROG_LIMB below), with a loud "FROG FALLBACK" warning.
  bat:            0 body (root), 1 head, wings WL, WR (arm, fore, hand: 2..7), legs LL, LR (8, 9).
                  Axes are measured on the model (flattest direction = up/down, widest = wing tips,
                  belly = the paler side, head = the yellower end of the body). The body width and wing tips are measured; joints sit
                  at fixed shares of the wing length.

If a model is turned the wrong way, the automatic choice can be overruled without changing the
code by setting W3D_UP and / or W3D_HEAD to a raw axis such as +Z or -Y.

---- <id>.w3d.bin layout (little-endian; must agree with web/js/mesh3d.js) ----
Sections follow each other in this order. Each section starts on a multiple of 4 bytes
(zero padding in between). V = corner count, T = triangle count; both are in the json,
together with the exact byte offset of every section ("layout").
  1. positions  float32 x 3 x V   x, y, z in the standard frame
  2. normals    int8    x 3 x V   unit normal times 127
  3. colours    uint8   x 3 x V   red, green, blue
  4. joints     uint8   x 4 x V   bone numbers, strongest first
  5. weights    uint8   x 4 x V   bone weights, each row adds up to exactly 255
  6. indices    uint16 x 3 x T    (uint32 when V > 65535; see "indexType" in the json)
  7. uvs        uint16 x 2 x V    the corner's place in the skin picture: across, down; 0..65535 = the
                                  picture's full width / height (row 0 is the top). Only when the json's
                                  "texture" is not null.
Format version 2 (version 1 had no uvs and no skin picture).

Only needs numpy, scipy, trimesh and Pillow. Used in the cloud test workflow.
The script ends with exit code 0 and the line "BUILD3D OK" when the files were written.
Anything that stops it prints a line starting "BUILD3D ERROR:". Doubts about quality are
printed as "WARNING:" and never stop it.
"""
import json
import os
import sys
import traceback

import numpy as np
import trimesh
from PIL import Image, ImageDraw
from scipy import ndimage
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components
from scipy.spatial import cKDTree

import skin3d

# ---------------------------------------------------------------- settings (all printed at the start)
TARGET_TRIANGLES = 12000     # size of the lightened mesh
WELD_TOL = 1e-6              # corners closer than this share of the model size count as one
HEAD_PRIOR = (1, 1)          # the raw models were seen with the head toward +Y: (axis number, sign)
FROG_UP_AXIS = 2             # ...and from above or below along Z (used for the frog, whose feet cannot be counted)
LENGTH_RATIO_TRUST = 1.2     # the measured long axis only overrules HEAD_PRIOR when this much longer
QUAD_UP_AXIS = 2             # four-legged animals: up is always this raw axis (+Z): the model keeps the picture's up
ROUND_FOOTPRINT = 1.3        # a footprint less than this many times longer than wide is too round to give the body direction
YAW_SCAN = 15                # the body direction is fine-tuned within this many degrees either way, for the best left-right mirror
YAW_SCAN_GAIN = 0.9          # ...but only if that makes the mirror miss smaller than this share of the unturned miss
HEAD_PRIOR_COS = 0.87        # body within about 30 degrees of raw Y: the head is toward +Y as described, whatever the head test says
HEAD_TEST_TRUST = 0.15       # otherwise the head test decides if its two ends differ by at least this much
UP_W_MIRROR = 1.0            # up test: weight of "the side axis this choice implies is the one the model mirrors best across" (feet score is 0..1)
UP_MIRROR_TRUST = 0.2        # the mirror test also fixes the body axis when the best axis beats the next by this share
DETECT_SLAB = 0.15           # share of the model looked at when testing an end for feet
DETECT_GRID = 48             # grid used for that test
DETECT_MIN_SHARE = 0.04      # a blob smaller than this share of the slab is ignored
HEAD_W_NARROW = 1.0          # head test: weight of "this end is narrower than the body"
HEAD_W_OVER = 0.4            # head test: weight of "this end sticks out further beyond the feet"
HEAD_W_CONTRAST = 0.8        # head test: weight of "this end has more light-and-dark detail (eyes, ears, nose)"
FOOT_SLAB = 0.15             # lowest share of the height used to find the four feet
MIN_CLUSTER_POINTS = 25      # fewer points than this in a foot cluster is an error
GRID_CELL = 0.015            # leg tracking: floor grid cell (body lengths)
LEVEL_STEP = 0.0125          # leg tracking: slice thickness (body lengths)
TRACK_RADIUS = 0.10          # leg tracking: how far from the last centre a slice may be
AREA_JUMP = 2.2              # a leg ends where its slice gets this many times wider than usual
FORCED_AREA_JUMP = 5.0       # ...the same, while a leg is being followed up to its partner's height
CENTRE_JUMP = 0.06           # ...or where its centre jumps this far in one slice
MIN_LEVELS = 3               # a leg needs at least this many slices
MAX_LEG_TOP = 0.70           # a leg never goes higher than this share of the height
PAIR_TOP_TOL = 0.30          # left and right leg tops further apart than this share: follow the shorter one higher
HIP_INSET = 0.30             # hip/shoulder joint sits this share of the leg length above the leg top
HIP_BODY_LIMIT = 0.60        # ...but no higher than this share of the body thickness above it
ANKLE_FRAC = 0.16            # ankle height as a share of the leg length
HIND_HIP_HEIGHT = 0.58       # hopper hind leg: hip height as a share of the height of the back above the ground
HIND_HIP_MIN_RISE = 0.30     # ...and at least this share of the body thickness above the leg top
HIND_HIP_BACK = 0.5          # ...set back behind the knee by this share of its height above the knee
Z_KNEE_FRAC = 0.80           # hopper hind leg: knee height as a share of the visible leg
Z_HOCK_FRAC = 0.40           # hopper hind leg: hock height as a share of the visible leg
THIGH_PAD = 1.6              # hopper hind leg: body surface within this many leg radii of the thigh bone follows it
THIGH_SHARE = 0.85           # ...this strongly
NECK_SHARE = 0.40            # share of the part ahead of the shoulders that is neck (the rest is head)
BODY_SIGMA = 0.06            # softness of the blend between body bones (body lengths)
LEG_SIGMA_FRAC = 0.045       # softness of the blend between leg bones (share of hip height): small, so knees bend like joints, not like rubber
LEG_SIGMA_MIN = 0.012        # ...but never sharper than this (body lengths), so short legs do not crease
LEG_KEEP = 0.5               # share of the unsmoothed weights a walking leg's corners keep (the smoothing would soften the joints again)
STATION_GAP = 2              # feet in a row: runs of feet along the body count as separate when this many half floor cells lie empty between them
LEG_BORROW = 0.4             # a leg followed for less than this share of its partner's slices is placed like its partner instead
LEG_WEAK = 0.3               # warn when a leg leads fewer corners than this share of the typical leg
TAIL_BIN = 0.02              # tail: slice thickness along the body used to find its centre line
TAIL_BEND_MIN = 0.04         # tail: straightened only if it leaves the body's mid-plane by more than this (body lengths)
TAIL_RAMP = 0.06             # tail: the straightening fades in over this length behind the hips
EAR_THIN = 0.45              # ears: a crest on top of the head is thinner than this share of the head's width...
EAR_MIN_H = 0.22             # ...at least this share of the head's width tall (the round top of a skull is far lower)...
EAR_MAX_H = 1.0              # ...and at most this
EAR_APART = 0.30             # ears: the two ears made from one crest sit this share of the head's width either side of the middle
EAR_LEAN = 0.25              # ...leaning outward by this much sideways for every unit of height
EAR_STUMP = 0.1              # ...and the crest itself is flattened to this share of its height
HEAD_TURN_WARN = 15          # warn when the head is turned more than this many degrees out of the body's line
TOP_BLEND = 0.15             # the leg starts to hand over to the body this share below its top
RADIUS_PAD = 1.15            # corners within this many leg radii of the hip line follow the leg
RADIUS_FADE = 1.9            # ...fading to nothing at this many radii
SIDE_RAMP = 0.5              # a leg's pull on the body fades to nothing at the midline, over this share of the hip's distance from it
SMOOTH_ROUNDS = 3            # rounds of weight smoothing over mesh neighbours
SMOOTH_MIX = 0.5             # how much each round moves a corner toward its neighbours
Z_LEG_SIGMA_FRAC = 0.035     # hopper hind leg: sharper blend between its bones (share of hip height), so each part stays stiff
Z_LEG_KEEP = 0.75            # hopper hind leg: share of the unsmoothed weights its corners keep
FROG_VOXEL = 0.012           # frog: size of the small cubes the model is filled with to find its limbs (body lengths)
FROG_OPEN_R = 0.065          # frog: anything thinner than this radius is a limb, anything fatter is body
FROG_PROTRUDE = 0.045        # frog: a thin piece must stick out at least this far from the body to count as a limb
FROG_MIN_LIMB = 60           # frog: ...and be at least this many cubes
FROG_MIN_ATTACH_GAP = 0.15   # frog: shoulder and hip of one side must be at least this far apart along the body
FROG_HIP_SPAN = 0.07         # frog: the hip is the rearmost part, this long, of where the hind leg touches the body
FROG_MIN_STEPS = 6          # frog: a limb must be at least this many cubes long, measured through the limb
FROG_MIRROR_R_MIN = 0.03     # frog: a limb that was not found takes the cubes within this distance of its bones at least...
FROG_MIRROR_R_MAX = 0.08     # ...and this at most (in between: as thick as its partner on the other side)
BAT_BODY_STRIP = 0.12        # bat: the body strip used for the belly and head tests is this share of the half span either side of the middle
BAT_HEAD_W_SHAPE = 1.0       # bat head test: weight of "this end of the body is fatter and wider"
BAT_HEAD_W_COLOUR = 0.5      # bat head test: weight of "this end is more yellow-orange"
BAT_JOINT_BLEND = 0.06       # bat: share of the wing length over which two neighbouring wing bones blend
BAT_HEAD_CLOSE = 0.1         # bat head test: a total nearer zero than this, with shape and colour disagreeing, is settled by colour on the top surface
BAT_MIRROR_SCAN = 0.25       # bat: the mirror plane is looked for within this share of the width either side of the middle
BAT_SWAP_GAIN = 0.6          # bat: body and wing axes are swapped only if that makes it this many times more symmetric
BAT_SYMMETRY_WARN = 0.06     # bat: warn if the mirrored wings miss each other by more than this share of the span
FROG_BINS = 14               # frog: slices along a limb used to find its centre line and its two bends
FROG_JOINT_BLEND = 0.10      # frog: share of a limb's length over which two neighbouring limb bones blend
FROG_COLLAR = 0.15           # frog: share of a limb's length, from the body, over which the body lets go of it
FROG_COLLAR_MIN = 0.5        # frog: how strongly the limb already holds its corners right at the body
FROG_COLLAR_R = 0.08         # frog: body corners further than this from a limb's root never follow that limb
FROG_LIMB_KEEP = 0.6         # frog: share of the unsmoothed weights that limb corners keep
FROG_BODY_SIGMA = 0.10       # frog: softness between body bones
FROG_LIMB_SIGMA = 0.05       # frog: softness between the bones of one limb
FROG_LEG_Z0 = 0.42           # frog: corners further out than this share of the half width start to follow the hind leg
FROG_LEG_Z1 = 0.62           # ...and follow it fully from here
FROG_LEG_X0 = 0.08           # frog: hind legs only reach forward to about here (fading out by FROG_LEG_X1)
FROG_LEG_X1 = 0.22
FROG_ARM_Y0 = 0.30           # frog: corners lower than this share of the height (in front) follow the arm fully
FROG_ARM_Y1 = 0.46           # ...fading out by here
FROG_ARM_X0 = 0.02           # frog: arms start about here (fully from FROG_ARM_X1)
FROG_ARM_X1 = 0.12
FROG_ARM_Z0 = 0.15           # frog: arms start this far from the midline (share of half width), fully from FROG_ARM_Z1
FROG_ARM_Z1 = 0.30
BAT_BODY_THIN = 0.40         # bat: the body ends where the model gets thinner than this share of its middle
BAT_BODY_MIN = 0.06          # bat: body half width is kept between these shares of the half span
BAT_BODY_MAX = 0.40
BAT_WING_IN = 0.9            # bat: the wing starts to take over at this many body half widths from the midline
BAT_WING_OUT = 1.8           # ...and has taken over fully here
BAT_WING_SIGMA = 0.10        # bat: softness between wing bones (share of the wing length)
BAT_BODY_SIGMA = 0.08        # bat: softness between body and head
BAT_ELBOW = 0.22             # bat: elbow and wrist as shares of the wing length from the body's edge
BAT_WRIST = 0.50
SIZE_LIMIT = 600 * 1024      # wanted size of json + bin + skin picture
SKIN_CORNER_GROWTH = 1.35    # unwrapping the skin doubles some corners: the corner count is expected to grow by about this factor
SKIN_MIN_ROOM = 150 * 1024   # the skin picture is always allowed at least this many bytes
TILE = 520                   # rig-check picture: size of one view

# Frog joints as shares of the model's box. Body points: (x, height share); their height is then measured
# on the mesh where possible. Limb points: (x, height share, share of the half width out from the midline).
# x runs from -0.5 (rump) to +0.5 (snout).
FROG_BODY = {"pelvis": (-0.36, 0.30), "mid": (-0.08, 0.45), "neck": (0.20, 0.60), "snout": (0.48, 0.72)}
FROG_LIMB = {
    "shoulder": (0.16, 0.42, 0.42), "elbow": (0.20, 0.24, 0.62), "wrist": (0.30, 0.07, 0.50), "fingers": (0.40, 0.0, 0.55),
    "hip": (-0.36, 0.24, 0.30), "knee": (0.02, 0.26, 0.86), "ankle": (-0.36, 0.08, 0.66), "toes": (0.02, 0.0, 0.84),
}

PALETTE = [
    (110, 100, 90), (165, 155, 140), (215, 205, 185), (240, 200, 60), (250, 140, 30),
    (220, 40, 40), (250, 130, 130), (140, 0, 0),
    (40, 90, 220), (130, 170, 250), (0, 30, 140),
    (30, 160, 60), (130, 225, 150), (0, 90, 20),
    (160, 50, 200), (215, 150, 240), (90, 0, 130),
]
AXES = "XYZ"


def fail(msg):
    print("BUILD3D ERROR: " + msg, flush=True)
    print("::error::build3d: " + msg, flush=True)
    sys.exit(2)


def warn(msg):
    print("WARNING: " + msg, flush=True)


def smoothstep(a, b, x):
    t = np.clip((x - a) / np.maximum(b - a, 1e-9), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def r5(a):
    return [round(float(x), 5) for x in a]


def axis_name(axis, sign):
    return ("+" if sign > 0 else "-") + AXES[axis]


def override(name):
    """Reads an axis such as +Z or -Y from the environment, or None."""
    text = os.environ.get(name, "").strip().upper()
    if not text:
        return None
    if len(text) == 2 and text[0] in "+-" and text[1] in AXES:
        print("%s=%s given: the automatic choice is overruled" % (name, text))
        return AXES.index(text[1]), (1 if text[0] == "+" else -1)
    warn("%s=%r is not understood (use +X, -X, +Y, -Y, +Z or -Z): ignored" % (name, text))
    return None


# ---------------------------------------------------------------- loading and cleaning
def load_mesh(path):
    mesh = trimesh.load(path, force="mesh")
    v = np.asarray(mesh.vertices, dtype=np.float64)
    f = np.asarray(mesh.faces, dtype=np.int64)
    try:
        c = np.asarray(mesh.visual.vertex_colors)[:, :3].astype(np.float64)
        if len(c) != len(v):
            raise ValueError("colour count %d, corner count %d" % (len(c), len(v)))
    except Exception as err:  # noqa: BLE001
        print("no usable colours (%s): using grey" % err)
        c = np.full((len(v), 3), 150.0)
    return v, f, c


def drop_bad_faces(f):
    ok = (f[:, 0] != f[:, 1]) & (f[:, 1] != f[:, 2]) & (f[:, 0] != f[:, 2])
    return f[ok]


def weld(v, f, c):
    """Corners at the same place become one corner, so the surface is properly joined up."""
    span = float(np.ptp(v, axis=0).max()) or 1.0
    key = np.round((v - v.min(0)) / (span * WELD_TOL)).astype(np.int64)
    _, first, inv = np.unique(key, axis=0, return_index=True, return_inverse=True)
    inv = np.asarray(inv).ravel()
    return v[first], drop_bad_faces(inv[f]), c[first]


def largest_piece(v, f, c):
    n = len(v)
    i = np.concatenate([f[:, 0], f[:, 1], f[:, 2]])
    j = np.concatenate([f[:, 1], f[:, 2], f[:, 0]])
    graph = coo_matrix((np.ones(len(i), dtype=np.int32), (i, j)), shape=(n, n))
    count, label = connected_components(graph, directed=False)
    face_label = label[f[:, 0]]
    sizes = np.bincount(face_label, minlength=count)
    keep = int(sizes.argmax())
    top = np.sort(sizes)[::-1][:6]
    print("connected pieces: %d, triangles in the biggest ones: %s (keeping the first)" % (count, top.tolist()))
    fk = f[face_label == keep]
    used = np.unique(fk)
    remap = np.full(n, -1, dtype=np.int64)
    remap[used] = np.arange(len(used))
    return v[used], remap[fk], c[used], {"pieces": int(count), "largest": top.tolist()}


def face_outward(v, f):
    """Makes every triangle face outward (checked by the sign of the enclosed volume)."""
    p = v - v.mean(0)
    vol = float(np.einsum("ij,ij->i", p[f[:, 0]], np.cross(p[f[:, 1]], p[f[:, 2]])).sum() / 6.0)
    print("enclosed volume %.5f (%s)" % (vol, "triangles already face outward" if vol >= 0 else "triangles faced inward: flipped"))
    return (f if vol >= 0 else f[:, ::-1].copy()), vol


def dense_points(v, f):
    """The corners plus evenly spread points inside every triangle (fewer per triangle on a big mesh)."""
    n = 3 if len(f) < 80000 else 2
    out = [v]
    for i in range(n + 1):
        for j in range(n + 1 - i):
            k = n - i - j
            if n in (i, j, k):
                continue                                   # that is a corner: already there
            out.append((v[f[:, 0]] * i + v[f[:, 1]] * j + v[f[:, 2]] * k) / float(n))
    return np.vstack(out)


# ---------------------------------------------------------------- which way is up, which way is forward
def two_means(vals):
    """Splits numbers into a low and a high group. Returns (is_high, low centre, high centre)."""
    a, b = float(vals.min()), float(vals.max())
    hi = np.zeros(len(vals), dtype=bool)
    for _ in range(40):
        hi = np.abs(vals - b) < np.abs(vals - a)
        if hi.all() or not hi.any():
            break
        na, nb = float(vals[~hi].mean()), float(vals[hi].mean())
        if abs(na - a) + abs(nb - b) < 1e-9:
            break
        a, b = na, nb
    return hi, a, b


def spread(vals):
    return float(np.percentile(vals, 98) - np.percentile(vals, 2))


def end_score(points, axis, sign):
    """How much the end of the model toward sign*axis looks like feet: a few small separate blobs."""
    u = points[:, axis] * sign
    lo, hi = float(u.min()), float(u.max())
    sel = u > hi - DETECT_SLAB * (hi - lo)
    others = [a for a in range(3) if a != axis]
    q = points[:, others]
    qmin = q.min(0)
    qspan = np.maximum(q.max(0) - qmin, 1e-9)
    n = DETECT_GRID

    def grid(pts):
        ij = np.clip(((pts - qmin) / qspan * n).astype(int), 0, n - 1)
        g = np.zeros((n, n), dtype=bool)
        g[ij[:, 0], ij[:, 1]] = True
        return g

    full = ndimage.binary_fill_holes(grid(q))
    slab = ndimage.binary_fill_holes(grid(q[sel]))
    lab, count = ndimage.label(slab, structure=np.ones((3, 3), dtype=int))
    blobs = 0
    if count:
        sizes = np.bincount(lab.ravel())[1:]
        blobs = int((sizes >= max(2.0, DETECT_MIN_SHARE * sizes.sum())).sum())
    fill = float(slab.sum()) / max(1.0, float(full.sum()))
    blob_score = {1: 0.15, 2: 0.45, 3: 0.7, 4: 1.0}.get(blobs, 0.5 if blobs > 4 else 0.0)
    return {"blobs": blobs, "fill": round(fill, 3), "score": round(blob_score * (1.0 - min(fill, 1.0)), 3)}


def head_end_scores(points, v, c, down_axis, down_sign, long_axis):
    """Scores both ends of the body for "this is the head". Returns (sign of the head end, confidence, details).

    Three clues, each compared between the two ends: the head end is narrower than the body, it has
    more light-and-dark detail above mid height (eyes, ears, nose), and it sticks out further beyond the feet.
    """
    lat_axis = 3 - down_axis - long_axis
    u = points[:, down_axis] * down_sign                 # bigger = lower down
    lo_u, hi_u = float(u.min()), float(u.max())
    t = points[:, long_axis]
    feet = t[u > hi_u - DETECT_SLAB * (hi_u - lo_u)]
    if len(feet) < 8:
        return 1, 0.0, []
    _, ca, cb = two_means(feet)
    tmin, tmax = float(t.min()), float(t.max())
    over = [max(ca - tmin, 1e-6), max(tmax - cb, 1e-6)]
    lat = points[:, lat_axis]
    body_w = max(spread(lat), 1e-6)
    tv, uv = v[:, long_axis], v[:, down_axis] * down_sign
    lum = c @ np.array([0.3, 0.6, 0.1])
    upper = uv < (lo_u + hi_u) / 2.0
    ends = []
    for e in (0, 1):
        a, b = (tmin + 0.25 * over[0], tmin + 0.65 * over[0]) if e == 0 else (tmax - 0.65 * over[1], tmax - 0.25 * over[1])
        band = (t >= a) & (t <= b)
        width = spread(lat[band]) / body_w if int(band.sum()) >= 20 else 1.0
        sel = ((tv < ca) if e == 0 else (tv > cb)) & upper
        contrast = float(lum[sel].std()) if int(sel.sum()) >= 20 else 0.0
        ends.append({"end": axis_name(long_axis, -1 if e == 0 else 1), "overhang": round(over[e], 4),
                     "width": round(float(width), 3), "contrast": round(contrast, 2)})
    total_over = over[0] + over[1]
    total_con = (ends[0]["contrast"] + ends[1]["contrast"]) or 1.0
    for e in (0, 1):
        ends[e]["score"] = round(HEAD_W_NARROW * (1.0 - min(ends[e]["width"], 1.5)) + HEAD_W_OVER * over[e] / total_over
                                 + HEAD_W_CONTRAST * ends[e]["contrast"] / total_con, 3)
        print("  head test, end toward %s: sticks out %.3f beyond the feet, width %.2f of the body, detail %.1f -> score %.3f"
              % (ends[e]["end"], ends[e]["overhang"], ends[e]["width"], ends[e]["contrast"], ends[e]["score"]))
    sign = 1 if ends[1]["score"] >= ends[0]["score"] else -1
    return sign, abs(ends[1]["score"] - ends[0]["score"]), ends


def make_rot(fwd_axis, fwd_sign, up_axis, up_sign):
    if fwd_axis == up_axis:
        fail("forward and up cannot both be the raw %s axis" % AXES[fwd_axis])
    fwd = np.zeros(3)
    fwd[fwd_axis] = fwd_sign
    up = np.zeros(3)
    up[up_axis] = up_sign
    side = np.cross(fwd, up)
    k = int(np.abs(side).argmax())
    return np.stack([fwd, up, side]), axis_name(k, 1 if side[k] > 0 else -1)


def detect_axes(points, v, c):
    """Four-legged animals: the feet end is found by counting separate blobs at each end."""
    ext = np.ptp(points, axis=0)
    print("raw size along X, Y, Z: %s" % np.round(ext, 4).tolist())
    # An animal is its own mirror image left to right, but not top to bottom or front to back. So the raw axis
    # about which the model mirrors best is the side axis, and "down" must be one of the other two.
    gaps = []
    for axis in range(3):
        order = [a for a in range(3) if a != axis] + [axis]
        _, g, _ = mirror_plane(points[:, order])
        gaps.append(g * float(ext[axis]))                              # mean miss distance, in model units
    second = sorted(gaps)[1]

    def mirror_bonus(axis):
        return float(np.clip((second - gaps[axis]) / max(second, 1e-9), 0.0, 1.0))   # only the best-mirroring axis gets more than 0

    print("  mirror test: mirrored across X, Y, Z the model misses itself by %s (the smallest marks the side axis)" % np.round(gaps, 4).tolist())
    scores, best = {}, None
    for axis in range(3):
        for sign in (1, -1):
            s = end_score(points, axis, sign)
            key = axis_name(axis, sign)
            rest = [a for a in range(3) if a != axis]
            side_axis = min(rest, key=lambda a: gaps[a])
            bonus = mirror_bonus(side_axis)
            total = s["score"] + UP_W_MIRROR * bonus
            s["mirror"], s["total"] = round(bonus, 3), round(total, 3)
            scores[key] = s
            print("  down candidate %s: %d foot blobs, fill %.3f, feet score %.3f; side axis would be %s, mirror score %.3f; total %.3f"
                  % (key, s["blobs"], s["fill"], s["score"], AXES[side_axis], bonus, total))
            if best is None or total > best[4]:
                best = (axis, sign, s["score"], key, total)
    print("  (the candidates above are printed for information only: for four-legged animals up is always raw +%s, "
          "because the pictures show the animal upright and the model keeps the picture's up)" % AXES[QUAD_UP_AXIS])
    up_axis, up_sign = QUAD_UP_AXIS, 1
    forced_up = override("W3D_UP")
    if forced_up:
        up_axis, up_sign = forced_up
    up_key, down_key = axis_name(up_axis, up_sign), axis_name(up_axis, -up_sign)
    down_score = scores[down_key]["score"]
    if scores[down_key]["blobs"] != 4:
        warn("the feet end (raw %s) shows %d blobs, not 4" % (down_key, scores[down_key]["blobs"]))
    up = np.zeros(3)
    up[up_axis] = up_sign

    # Which way the body points, seen from above. The picture may be a three-quarter view, so the body can lie
    # at any angle. It is the long direction of the footprint of the upper half of the model (the upper half,
    # so that splayed legs matter less).
    hz = [a for a in range(3) if a != up_axis]
    height = points[:, up_axis] * up_sign
    upper = points[height > (height.min() + height.max()) / 2.0][:, hz]
    q = upper - upper.mean(0)
    vals, vecs = np.linalg.eigh(q.T @ q / max(len(q), 1))
    fwd0 = np.zeros(3)
    fwd0[hz[0]], fwd0[hz[1]] = vecs[0, 1], vecs[1, 1]
    fwd0 /= max(float(np.linalg.norm(fwd0)), 1e-9)
    print("  body axis: the upper half's footprint is %.2f times longer than wide; long direction = raw %s"
          % (float(np.sqrt(vals[1] / max(vals[0], 1e-12))), vec_name(fwd0)))
    if vals[1] < ROUND_FOOTPRINT * ROUND_FOOTPRINT * vals[0]:
        told = np.zeros(3)
        told[HEAD_PRIOR[0]] = 1.0
        told = told - up * float(told @ up)
        if float(np.linalg.norm(told)) > 1e-6:
            fwd0 = told / float(np.linalg.norm(told))
        warn("the animal's footprint is nearly round, so its long direction says little: the body is taken to lie along raw %s as described, "
             "then fine-tuned by the mirror check (set W3D_HEAD to overrule)" % AXES[HEAD_PRIOR[0]])

    # Fine adjustment: an animal is its own mirror image left to right, so turn a few degrees either way and
    # keep the angle at which it mirrors best about its mid-plane.
    sample = points[:: max(1, len(points) // 4000)]

    def turned(deg):
        a = np.radians(deg)
        fwd = fwd0 * np.cos(a) + np.cross(up, fwd0) * np.sin(a)
        return fwd, np.cross(fwd, up)

    def miss(deg):
        fwd, side = turned(deg)
        return mirror_plane(sample @ np.stack([fwd, up, side]).T)[1]

    miss0 = miss(0)
    best_deg, best_miss = 0, miss0
    for deg in range(-YAW_SCAN, YAW_SCAN + 1):
        if deg:
            m = miss(deg)
            if m < best_miss:
                best_deg, best_miss = deg, m
    if best_miss > YAW_SCAN_GAIN * miss0:
        best_deg, best_miss = 0, miss0                                  # not clearly better: leave it
    fwd, side = turned(best_deg)
    print("  mirror check: turned as measured the two sides miss each other by %.2f%% of the width; best within +-%d degrees is %+d degrees "
          "(%.2f%%); using %+d" % (miss0 * 100, YAW_SCAN, best_deg, best_miss * 100, best_deg))

    # Which end is the head. The test works in the turned frame: there the body runs along X and up is Y.
    turn = np.stack([fwd, up, side])
    print("  head test (in the turned frame: +X = toward raw %s, -X = the other end):" % vec_name(fwd))
    det_sign, conf, ends = head_end_scores(points @ turn.T, v @ turn.T, c, 1, -1, 0)
    prior_axis, prior_sign = HEAD_PRIOR
    prior = np.zeros(3)
    prior[prior_axis] = prior_sign
    along = float(fwd @ prior)
    told_sign = 1 if along >= 0 else -1
    if abs(along) >= HEAD_PRIOR_COS:
        head_sign, source = told_sign, "as told (the body lies close to raw %s)" % axis_name(prior_axis, prior_sign)
        if det_sign != told_sign:
            warn("the head test prefers the other end (by %.3f), but the model was described with the head toward %s: keeping the description"
                 % (conf, axis_name(prior_axis, prior_sign)))
    elif conf >= HEAD_TEST_TRUST:
        head_sign, source = det_sign, "from the head test"
    else:
        head_sign, source = told_sign, "the head test is weak, so the end on the raw %s side is taken (the pictures face that way)" % axis_name(prior_axis, prior_sign)
        warn("the head test is weak (%.3f): the head is taken as the end on the raw %s side (set W3D_HEAD to overrule)" % (conf, axis_name(prior_axis, prior_sign)))
    fwd = fwd * head_sign
    forced_head = override("W3D_HEAD")
    if forced_head:
        want = np.zeros(3)
        want[forced_head[0]] = forced_head[1]
        want = want - up * float(want @ up)
        if float(np.linalg.norm(want)) < 1e-6:
            fail("forward and up cannot both be the raw %s axis" % AXES[up_axis])
        fwd, source = want / float(np.linalg.norm(want)), "W3D_HEAD"
    side = np.cross(fwd, up)
    yaw = float(np.degrees(np.arctan2(float(np.cross(prior, fwd) @ up), float(prior @ fwd))))
    print("DETECTED  up (the back) = raw %s, feet toward raw %s (feet score %.3f)" % (up_key, down_key, down_score))
    print("DETECTED  head = raw %s (%s; the head test alone says %s, by %.3f)"
          % (vec_name(fwd), source, vec_name(turn[0] * det_sign), conf))
    print("DETECTED  yaw: the body is turned %+.1f degrees from raw %s, about the up axis" % (yaw, axis_name(prior_axis, prior_sign)))
    print("DETECTED  the animal's right side = raw %s (follows from the two above, nothing is mirrored)" % vec_name(side))
    diag = {"rawExtent": r5(ext), "feetScores": scores, "up": up_key, "feet": down_key, "head": vec_name(fwd),
            "headSource": source, "headShapeTest": vec_name(turn[0] * det_sign), "headShapeConfidence": round(conf, 3), "headEnds": ends,
            "right": vec_name(side), "yawDegrees": round(yaw, 2), "yawFineTune": int(best_deg), "mirrorMiss": round(best_miss, 4)}
    return np.stack([fwd, up, side]), diag


def vec_name(d):
    return "(%.2f, %.2f, %.2f)" % (d[0], d[1], d[2])


def mirror_gap(q, z0=None):
    """How far a cloud of points (columns: forward, up, side) is from being its own mirror image left to
    right about the plane side = z0 (default: the middle of its side-to-side extent): the mean distance from
    a mirrored point to the nearest real one, as a share of the side-to-side size."""
    if len(q) > 4000:
        q = q[:: len(q) // 4000]
    if z0 is None:
        z0 = (q[:, 2].min() + q[:, 2].max()) / 2.0
    q = q - np.array([0.0, 0.0, z0])
    d, _ = cKDTree(q).query(q * np.array([1.0, 1.0, -1.0]))
    return float(d.mean()) / max(float(np.ptp(q[:, 2])), 1e-9)


def mirror_plane(q):
    """The side-to-side position of the plane about which the cloud is most nearly its own mirror image.
    Returns (position, score there, score at the middle of the extent). Falls back to the middle."""
    mid, size = (q[:, 2].min() + q[:, 2].max()) / 2.0, float(np.ptp(q[:, 2]))
    base = mirror_gap(q, mid)
    best_z, best = mid, base
    for off in np.linspace(-BAT_MIRROR_SCAN, BAT_MIRROR_SCAN, 41):
        g = mirror_gap(q, mid + off * size)
        if g < best - 1e-9:
            best_z, best = mid + off * size, g
    if not np.isfinite(best):
        return float(mid), base, base
    return float(best_z), best, base


def bat_axes(points, v, f, c, ext):
    """Which way the bat lies, measured on the model itself (it can sit at any angle in the raw frame):
    the flattest direction is up/down, the widest direction of the flat sheet is the wing-tip axis and the
    remaining one is the body. The belly is the paler side; the head is the end of the body with the most
    yellow (nose and ears). W3D_UP and W3D_HEAD overrule the result with a raw axis.
    """
    centre = points.mean(0)
    centred = points - centre
    _, vecs = np.linalg.eigh(centred.T @ centred / len(centred))        # columns: flattest direction first, widest last
    thin, body, span = vecs[:, 0].copy(), vecs[:, 1].copy(), vecs[:, 2].copy()
    print("  bat shape: flattest direction %s, body direction %s, wing-tip direction %s" % (vec_name(thin), vec_name(body), vec_name(span)))
    # check: the two wings should be mirror images about the body's mid-plane
    gap = mirror_gap(centred @ np.stack([body, thin, span]).T)
    gap_other = mirror_gap(centred @ np.stack([span, thin, body]).T)
    print("  bat symmetry score: mirrored left-to-right the wings miss each other by %.1f%% of the span (0 = perfect mirror); "
          "with body and wing axes swapped it would be %.1f%%" % (gap * 100, gap_other * 100))
    if gap_other < BAT_SWAP_GAIN * gap:
        warn("the bat is far more symmetric about its widest direction than about the other one: the wings look partly folded, "
             "so the narrower direction is taken as the wing-tip axis")
        body, span, gap = span, body, gap_other
    if gap > BAT_SYMMETRY_WARN:
        warn("the bat's two wings are not close to mirror images (%.1f%% of the span): its axes may be wrong (set W3D_UP / W3D_HEAD to overrule)" % (gap * 100))
    lat_all, up_all = centred @ span, centred @ thin
    half = max(float(np.abs(lat_all).max()), 1e-9)
    inner, outer = np.abs(lat_all) < 0.2 * half, np.abs(lat_all) > 0.5 * half
    thick_in = float(np.percentile(up_all[inner], 98) - np.percentile(up_all[inner], 2)) if inner.any() else 0.0
    thick_out = float(np.percentile(up_all[outer], 98) - np.percentile(up_all[outer], 2)) if outer.any() else 0.0
    print("  bat body check: thickness in the middle %.3f, out on the wings %.3f" % (thick_in, thick_out))
    if thick_in < 1.3 * thick_out:
        warn("the middle of the bat is not clearly thicker than its wings: the body may not be where it is expected")
    up_dir, fwd_dir, source = thin, body, "measured"
    # Up or down: the belly is pale, nearly white fur and the back is darker and more coloured. Only the body
    # strip between the wings is looked at, because both faces of the wings are the same grey.
    nrm = corner_normals(v, f)
    lum = c @ np.array([0.3, 0.6, 0.1])
    sat = c.max(1) - c.min(1)                                           # 0 = grey or white, large = strongly coloured
    facing = nrm @ up_dir
    # where the body is, side to side: on the plane about which the bat is most nearly its own mirror image
    lat0, gap_best, _ = mirror_plane(np.stack([centred @ body, centred @ thin, lat_all], axis=1))
    print("  bat body strip: centred on the mirror plane at %.3f (symmetry score there %.1f%%), %.3f wide" % (lat0, gap_best * 100, 2 * BAT_BODY_STRIP * half))
    strip = np.abs((v - centre) @ span - lat0) < BAT_BODY_STRIP * half
    plus, minus = strip & (facing > 0.4), strip & (facing < -0.4)
    if int(plus.sum()) < 20 or int(minus.sum()) < 20:
        warn("too little of the bat's body strip faces up or down to test it: the whole surface is used instead")
        plus, minus = facing > 0.5, facing < -0.5
    lum_plus, lum_minus = (float(lum[plus].mean()) if plus.any() else 0.0), (float(lum[minus].mean()) if minus.any() else 0.0)
    sat_plus, sat_minus = (float(sat[plus].mean()) if plus.any() else 0.0), (float(sat[minus].mean()) if minus.any() else 0.0)
    pale_plus, pale_minus = lum_plus - sat_plus, lum_minus - sat_minus
    print("  bat up test (body strip only): the side facing %s has brightness %.1f and colour strength %.1f; the other side %.1f and %.1f"
          % (vec_name(up_dir), lum_plus, sat_plus, lum_minus, sat_minus))
    if pale_plus > pale_minus:
        up_dir = -up_dir
    print("  bat up test: the paler, greyer side is taken as the belly, so up = %s" % vec_name(up_dir))
    if abs(pale_plus - pale_minus) < 6:
        warn("both sides of the bat's body are about equally pale: up/down is a guess (set W3D_UP to overrule)")
    # Head end: the head is a rounded blob with two ears and an orange-yellow nose; the tail end is thin, with
    # two small yellow feet. So the fatter end of the body strip counts most, and its yellow-orange colour helps.
    rel = v - centre
    lat, upv, t = rel @ span - lat0, rel @ up_dir, rel @ fwd_dir
    central = np.abs(lat) < BAT_BODY_STRIP * half
    warm = (c[:, 0] + c[:, 1]) / 2.0 - c[:, 2]                          # yellow and orange are strong in red and green, weak in blue
    y_lo = y_hi = fat_lo = fat_hi = wide_lo = wide_hi = 0.0
    t0 = t1 = 0.0
    if int(central.sum()) >= 40:
        t0, t1 = float(np.percentile(t[central], 1)), float(np.percentile(t[central], 99))
        ends = []
        for a_, b_ in ((t0, t0 + 0.22 * (t1 - t0)), (t1 - 0.22 * (t1 - t0), t1)):
            sel = central & (t >= a_) & (t <= b_)
            wider = (np.abs(lat) < 2.0 * BAT_BODY_STRIP * half) & (t >= a_) & (t <= b_)
            if int(sel.sum()) < 10:
                ends.append((0.0, 0.0, 0.0))
                continue
            fat = float(np.percentile(upv[sel], 97) - np.percentile(upv[sel], 3))
            # how wide the thick part is here: corners well above or below the wing sheet
            mid_up = float(np.median(upv[wider]))
            bulge = wider & (np.abs(upv - mid_up) > 0.35 * fat)
            wide = float(np.percentile(lat[bulge], 95) - np.percentile(lat[bulge], 5)) if int(bulge.sum()) >= 10 else 0.0
            ends.append((float(np.percentile(warm[sel], 90)), fat, wide))
        (y_lo, fat_lo, wide_lo), (y_hi, fat_hi, wide_hi) = ends

    def lean(hi, lo):
        return (hi - lo) / max(abs(hi) + abs(lo), 1e-9)                # -1 .. 1, positive = the far end has more

    shape_lean = 0.6 * lean(fat_hi, fat_lo) + 0.4 * lean(wide_hi, wide_lo)
    colour_lean = lean(y_hi, y_lo)
    total = BAT_HEAD_W_SHAPE * shape_lean + BAT_HEAD_W_COLOUR * colour_lean
    print("  bat head test, shape: one end of the body is %.3f thick and %.3f wide, the other %.3f thick and %.3f wide (the head is the fat, wide end)"
          % (fat_lo, wide_lo, fat_hi, wide_hi))
    print("  bat head test, colour: yellow-orange strength of the two ends is %.1f and %.1f (nose leaf and ears; but the feet are yellow too)" % (y_lo, y_hi))
    print("  bat head test: shape leans %+.2f, colour leans %+.2f, together %+.2f (positive = the second end is the head)" % (shape_lean, colour_lean, total))
    head_source = "from the shape and colour of the body's ends"
    if shape_lean * colour_lean < 0 and abs(total) < BAT_HEAD_CLOSE:
        # Too close to call. The feet are yellow too, but they hang below; so look only at the top surface
        # right on the centre line, where the nose and ears are, and go by colour alone.
        top = (np.abs(lat) < 0.5 * BAT_BODY_STRIP * half) & (nrm @ up_dir > 0.3)
        top_lo, top_hi = top & (t <= t0 + 0.22 * (t1 - t0)), top & (t >= t1 - 0.22 * (t1 - t0))
        if int(top_lo.sum()) >= 5 and int(top_hi.sum()) >= 5:
            w_lo, w_hi = float(np.percentile(warm[top_lo], 90)), float(np.percentile(warm[top_hi], 90))
            total = lean(w_hi, w_lo)
            head_source = "from the yellow-orange of the top surface on the centre line"
            print("  bat head test: shape and colour disagree and are close, so only the top surface on the centre line is used: "
                  "yellow-orange %.1f and %.1f, leaning %+.2f" % (w_lo, w_hi, total))
    if total < 0:
        fwd_dir = -fwd_dir
    print("  bat head = %s" % vec_name(fwd_dir))
    if abs(total) < 0.08:
        warn("the two ends of the bat's body look alike: the head end is a guess (set W3D_HEAD to overrule)")
    elif shape_lean * colour_lean < 0:
        warn("shape and colour disagree about which end of the bat is the head: the stronger one was followed (set W3D_HEAD to overrule)")
    forced_up, forced_head = override("W3D_UP"), override("W3D_HEAD")
    if forced_up:
        up_dir = np.zeros(3)
        up_dir[forced_up[0]] = forced_up[1]
        source = "W3D_UP"
    if forced_head:
        fwd_dir = np.zeros(3)
        fwd_dir[forced_head[0]] = forced_head[1]
        head_source = "W3D_HEAD"
    fwd_dir = fwd_dir - up_dir * float(fwd_dir @ up_dir)
    if float(np.linalg.norm(fwd_dir)) < 1e-6:
        fail("forward and up cannot be the same direction")
    fwd_dir = fwd_dir / float(np.linalg.norm(fwd_dir))
    side = np.cross(fwd_dir, up_dir)
    print("DETECTED  up (the back) = raw %s (%s)" % (vec_name(up_dir), source))
    print("DETECTED  head = raw %s (%s)" % (vec_name(fwd_dir), head_source))
    print("DETECTED  the animal's right side = raw %s (follows from the two above, nothing is mirrored)" % vec_name(side))
    diag = {"rawExtent": r5(ext), "up": vec_name(up_dir), "head": vec_name(fwd_dir), "headSource": head_source, "upSource": source,
            "right": vec_name(side), "upClue": {"brightA": round(lum_plus, 2), "brightB": round(lum_minus, 2), "colourA": round(sat_plus, 2), "colourB": round(sat_minus, 2),
                                                 "yellowLow": round(y_lo, 2), "yellowHigh": round(y_hi, 2), "fatLow": round(fat_lo, 4), "fatHigh": round(fat_hi, 4)},
            "measured": {"flattest": r5(thin), "body": r5(body), "wingTips": r5(span), "mirrorGap": round(gap, 4),
                         "thickMiddle": round(thick_in, 4), "thickWings": round(thick_out, 4)}}
    return np.stack([fwd_dir, up_dir, side]), diag


def plan_axes(points, plan, v, f, c):
    """Frog and bat: their feet cannot be counted, so the axes come from the overall shape and from how
    the raw models were described (head toward +Y, seen from above or below along Z)."""
    ext = np.ptp(points, axis=0)
    print("raw size along X, Y, Z: %s" % np.round(ext, 4).tolist())
    prior_axis, prior_sign = HEAD_PRIOR
    clue = {}
    if plan == "bat":
        return bat_axes(points, v, f, c, ext)
    if plan != "frog":
        fail("no way to work out the axes for plan %r" % plan)
    else:
        fwd_axis, up_axis = prior_axis, FROG_UP_AXIS
        plus, minus = end_score(points, up_axis, 1), end_score(points, up_axis, -1)
        up_sign = -1 if plus["fill"] > minus["fill"] else 1          # a sitting frog is widest where it meets the ground
        clue = {"fillPlus": plus["fill"], "fillMinus": minus["fill"]}
        print("  frog up test: the end toward +%s fills %.3f of the footprint, the end toward -%s fills %.3f; the fuller end is taken as the ground"
              % (AXES[up_axis], plus["fill"], AXES[up_axis], minus["fill"]))
        if abs(plus["fill"] - minus["fill"]) < 0.08:
            warn("both ends of the frog fill about the same: up/down is a guess (set W3D_UP to overrule)")
    if fwd_axis == prior_axis:
        fwd_sign, source = prior_sign, "as told"
    else:
        fwd_sign, source = 1, "a guess"
        warn("the head axis worked out from the shape (%s) is not the one the models were described with (%s): the head direction is a guess (set W3D_HEAD to overrule)"
             % (AXES[fwd_axis], AXES[prior_axis]))
    forced_up, forced_head = override("W3D_UP"), override("W3D_HEAD")
    if forced_up:
        up_axis, up_sign = forced_up
    if forced_head:
        fwd_axis, fwd_sign, source = forced_head[0], forced_head[1], "W3D_HEAD"
    rot, side_key = make_rot(fwd_axis, fwd_sign, up_axis, up_sign)
    up_key, head_key = axis_name(up_axis, up_sign), axis_name(fwd_axis, fwd_sign)
    print("DETECTED  up (the back) = raw %s" % up_key)
    print("DETECTED  head = raw %s (%s)" % (head_key, source))
    print("DETECTED  the animal's right side = raw %s (follows from the two above, nothing is mirrored)" % side_key)
    return rot, {"rawExtent": r5(ext), "up": up_key, "head": head_key, "headSource": source, "right": side_key, "upClue": clue}


# ---------------------------------------------------------------- making the mesh lighter
def cluster_once(v, f, lo, cell):
    key = np.floor((v - lo) / cell).astype(np.int64)
    flat = key[:, 0] + key[:, 1] * 8192 + key[:, 2] * 8192 * 8192
    uniq, inv = np.unique(flat, return_inverse=True)
    inv = np.asarray(inv).ravel()
    nf = drop_bad_faces(inv[f])
    if len(nf):
        s = np.sort(nf, axis=1)
        n = np.int64(len(uniq))
        code = (s[:, 0] * n + s[:, 1]) * n + s[:, 2]
        _, first = np.unique(code, return_index=True)
        nf = nf[np.sort(first)]
    return len(uniq), inv, nf


def cluster_simplify(v, f, c, target):
    """Lightening: corners that fall in the same small box become one corner."""
    lo = v.min(0)
    small, big = 0.003, 0.12
    for _ in range(18):
        mid = float(np.sqrt(small * big))
        _, _, nf = cluster_once(v, f, lo, mid)
        if len(nf) > target:
            small = mid
        else:
            big = mid
    k, inv, nf = cluster_once(v, f, lo, big)
    counts = np.maximum(np.bincount(inv, minlength=k), 1).astype(np.float64)
    pos = np.stack([np.bincount(inv, weights=v[:, a], minlength=k) / counts for a in range(3)], axis=1)
    col = np.stack([np.bincount(inv, weights=c[:, a], minlength=k) / counts for a in range(3)], axis=1)
    used = np.unique(nf)
    remap = np.full(k, -1, dtype=np.int64)
    remap[used] = np.arange(len(used))
    print("lightened by merging corners in boxes of %.4f body lengths" % big)
    return pos[used], remap[nf], col[used], "boxes"


def simplify(v, f, c, target):
    try:
        mesh = trimesh.Trimesh(vertices=v, faces=f, process=False)
        light = mesh.simplify_quadric_decimation(face_count=target)
        sv = np.asarray(light.vertices, dtype=np.float64)
        sf = drop_bad_faces(np.asarray(light.faces, dtype=np.int64))
        if not (0.5 * target <= len(sf) <= 1.5 * target):
            raise ValueError("gave %d triangles, wanted about %d" % (len(sf), target))
        _, near = cKDTree(v).query(sv)
        print("lightened with trimesh's quadric method")
        return sv, sf, c[near], "quadric"
    except BaseException as err:  # noqa: BLE001  (a missing helper library may raise almost anything)
        if isinstance(err, KeyboardInterrupt):
            raise
        print("trimesh's quadric method is not usable here (%s): using the box method" % type(err).__name__)
    return cluster_simplify(v, f, c, target)


def corner_normals(v, f):
    fn = np.cross(v[f[:, 1]] - v[f[:, 0]], v[f[:, 2]] - v[f[:, 0]])     # length = twice the triangle's area
    n = np.zeros_like(v)
    for k in range(3):
        np.add.at(n, f[:, k], fn)
    length = np.linalg.norm(n, axis=1)
    bad = length < 1e-12
    n[bad] = (0.0, 1.0, 0.0)
    length[bad] = 1.0
    return n / length[:, None]


# ---------------------------------------------------------------- finding the four legs
class Leg:
    def __init__(self, name, front, side, cx, cz, count):
        self.name, self.front, self.side = name, front, side
        self.cx, self.cz, self.count = cx, cz, count
        self.started = self.stopped = False
        self.levels, self.masks = [], []       # one entry per slice, from the foot upward
        self.top, self.why = None, "reached the height limit"
        self.z = False                         # True for a hopper's hind leg (thigh, shin, long foot)
        self.seed = (cx, cz)                   # where its foot was found
        self.both = False                      # True when the model has a pair of legs side by side here that move as one leg
        self.borrowed = False                  # True when it could not be followed on the model and was placed like its partner


def foot_stations(low):
    """Where along the body the feet stand: runs of floor cells with feet in them, separated by empty cells.
    Returns [(x from, x to, number of separate foot blobs side by side there, their mean x, their mean z, points)]."""
    cell = GRID_CELL / 2.0                                              # finer than the leg tracking: the gaps between feet in a row are small
    x0 = float(low[:, 0].min())
    col = ((low[:, 0] - x0) / cell).astype(int)
    hist = np.bincount(col)
    full = hist >= max(3, 0.002 * len(low))
    runs, start, last, gap = [], None, 0, 0
    for i, on in enumerate(list(full) + [False] * STATION_GAP):
        if on:
            if start is None:
                start = i
            last, gap = i, 0
        elif start is not None:
            gap += 1
            if gap >= STATION_GAP:
                runs.append((start, last))
                start = None
    out = []
    for a, b in runs:
        pts = low[(col >= a) & (col <= b)]
        if b - a < 1 or len(pts) < 2 * MIN_CLUSTER_POINTS:
            continue
        z0 = float(pts[:, 2].min())
        occ = np.zeros((b - a + 1, int((float(pts[:, 2].max()) - z0) / cell) + 1), dtype=bool)
        occ[col[(col >= a) & (col <= b)] - a, ((pts[:, 2] - z0) / cell).astype(int)] = True
        lab, n = ndimage.label(occ, structure=np.ones((3, 3), dtype=int))
        sizes = np.bincount(lab.ravel())[1:]
        blobs = int((sizes >= max(2, DETECT_MIN_SHARE * sizes.sum())).sum()) if n else 0
        out.append((x0 + a * cell, x0 + (b + 1) * cell, blobs, float(pts[:, 0].mean()), float(pts[:, 2].mean()), len(pts)))
    return out


def shift_mask(m, sx, sz):
    """A yes/no grid moved by whole cells (what moves in from outside is 'no')."""
    out = np.zeros_like(m)
    nx, nz = m.shape
    xa, xb, za, zb = max(0, sx), min(nx, nx + sx), max(0, sz), min(nz, nz + sz)
    if xa < xb and za < zb:
        out[xa:xb, za:zb] = m[xa - sx:xb - sx, za - sz:zb - sz]
    return out


def find_legs(P):
    H = float(P[:, 1].max())
    low = P[P[:, 1] < FOOT_SLAB * H]
    if len(low) < 4 * MIN_CLUSTER_POINTS:
        fail("only %d points in the lowest %.0f%% of the model: cannot find feet" % (len(low), FOOT_SLAB * 100))
    is_front, x_hind, x_front = two_means(low[:, 0])
    print("feet: hind group at x = %.3f, front group at x = %.3f" % (x_hind, x_front))
    if x_front - x_hind < 0.15:
        warn("front and hind feet are only %.3f apart" % (x_front - x_hind))
    seeds = []
    # A picture of a walking animal shows its four legs in a row along the body. The model maker sometimes turns
    # each of the four into a PAIR of legs side by side (eight legs). Splitting the feet into front / hind and then
    # left / right would then cut one pair down the middle and leave the other pair to the body bones (it did, for
    # panda-red). So: when the feet stand at four places along the body and at least two of those places hold feet
    # side by side, every place becomes one leg (both of its legs move together), which is what the side view shows.
    stations = sorted(foot_stations(low))
    print("feet: %d places along the body with feet: %s" % (len(stations), "; ".join(
        "x %.3f..%.3f (%d side by side, %d points)" % (a, b, blobs, count) for a, b, blobs, _, _, count in stations)))
    in_a_row = len(stations) == 4 and sum(1 for st in stations if st[2] >= 2) >= 2
    if in_a_row:
        warn("the model has pairs of legs side by side at four places along the body (the picture shows the legs of a "
             "walking animal in a row): each pair is rigged as ONE leg. A source picture standing square would give a better model")
        # from the tail: the hind leg stretched back, the hind leg forward, the front leg back, the front leg forward
        for st, (name, front, side) in zip(stations, (("HR", False, 1), ("HL", False, -1), ("FR", True, 1), ("FL", True, -1))):
            seeds.append((name, front, side, st[3], st[4], st[5]))
            print("  foot %s: %d points around x = %.3f, z = %.3f (a pair of legs side by side)" % (name, st[5], st[3], st[4]))
        seeds = [seeds[3], seeds[2], seeds[1], seeds[0]]             # the order used everywhere: FL, FR, HL, HR
    for front in (() if in_a_row else (True, False)):
        part = low[is_front == front]
        if len(part) < 2 * MIN_CLUSTER_POINTS:
            fail("too few points (%d) among the %s feet" % (len(part), "front" if front else "hind"))
        is_right, z_left, z_right = two_means(part[:, 2])
        if z_right - z_left < 0.03:
            warn("%s left and right feet are only %.3f apart" % ("front" if front else "hind", z_right - z_left))
        for right in (False, True):
            pts = part[is_right == right]
            name = ("F" if front else "H") + ("R" if right else "L")
            if len(pts) < MIN_CLUSTER_POINTS:
                fail("foot %s has only %d points" % (name, len(pts)))
            seeds.append((name, front, 1 if right else -1, float(pts[:, 0].mean()), float(pts[:, 2].mean()), len(pts)))
            print("  foot %s: %d points around x = %.3f, z = %.3f, lowest y = %.3f" % (name, len(pts), seeds[-1][3], seeds[-1][4], pts[:, 1].min()))

    cell, dy = GRID_CELL, LEVEL_STEP
    x0, z0 = float(P[:, 0].min()) - 2 * cell, float(P[:, 2].min()) - 2 * cell
    nx = int(np.ceil((float(P[:, 0].max()) - x0) / cell)) + 3
    nz = int(np.ceil((float(P[:, 2].max()) - z0) / cell)) + 3
    ix = np.clip(((P[:, 0] - x0) / cell).astype(int), 0, nx - 1)
    iz = np.clip(((P[:, 2] - z0) / cell).astype(int), 0, nz - 1)
    lev = np.floor(P[:, 1] / dy).astype(int)
    nlev = int(np.ceil(MAX_LEG_TOP * H / dy))
    GX, GZ = np.meshgrid((np.arange(nx) + 0.5) * cell + x0, (np.arange(nz) + 0.5) * cell + z0, indexing="ij")
    eight = np.ones((3, 3), dtype=int)

    def stop(leg, k, why):
        leg.stopped, leg.top, leg.why = True, k * dy, why

    def track(force):
        """Follows every leg upward slice by slice. force: leg number -> height it must be followed to."""
        legs = [Leg(*s) for s in seeds]
        for leg in legs:
            leg.both = in_a_row
        for k in range(nlev):
            sel = lev == k
            if not sel.any():
                continue
            occ = np.zeros((nx, nz), dtype=bool)
            occ[ix[sel], iz[sel]] = True
            occ = ndimage.binary_fill_holes(occ)
            lab, _ = ndimage.label(occ, structure=eight)
            dist = np.stack([np.hypot(GX - leg.cx, GZ - leg.cz) for leg in legs])      # (4, nx, nz)
            owner = dist.argmin(0)                                                      # nearest leg for every cell
            for i, leg in enumerate(legs):
                if leg.stopped:
                    continue
                near = occ & (dist[i] <= TRACK_RADIUS)
                if not near.any():
                    if leg.started:
                        stop(leg, k, "nothing found above it")
                    continue
                j = np.unravel_index(np.where(near, dist[i], np.inf).argmin(), near.shape)
                if leg.both:                                  # every piece near this place: the two legs standing side by side
                    region = np.isin(lab, np.unique(lab[near & (owner == i)])) & (lab > 0) & (owner == i)
                else:
                    region = (lab == lab[j]) & (owner == i)   # this leg's share of the piece it stands in
                if not region.any():
                    if leg.started:
                        stop(leg, k, "nothing found above it")
                    continue
                xs, zs = GX[region], GZ[region]
                width_x, width_z = float(xs.max() - xs.min()) + cell, float(zs.max() - zs.min()) + cell
                # a pair of legs is measured by the floor it really covers (the gap between the two does not count)
                area = float(region.sum()) * cell * cell if leg.both else np.pi / 4.0 * width_x * width_z
                cx, cz = float(xs.mean()), float(zs.mean())
                forced = i in force and k * dy < force[i][0] - 1e-9
                if len(leg.levels) >= MIN_LEVELS:
                    usual = float(np.median([lv["area"] for lv in leg.levels]))
                    if forced:                                # curled toes or claws make thin first slices: measure against the partner too
                        usual = max(usual, force[i][1])
                    if area > (FORCED_AREA_JUMP if forced else AREA_JUMP) * usual:
                        stop(leg, k, "the slice got %.1f times wider (it joins the body)" % (area / usual))
                        continue
                    if not forced and np.hypot(cx - leg.cx, cz - leg.cz) > CENTRE_JUMP:
                        stop(leg, k, "the centre jumped")
                        continue
                leg.started = True
                leg.levels.append({"k": k, "y": (k + 0.5) * dy, "cx": cx, "cz": cz, "area": area, "xmax": float(xs.max()) + cell / 2})
                leg.masks.append(ndimage.binary_dilation(region, structure=np.ones((3, 3), dtype=bool)))
                leg.cx, leg.cz = cx, cz
        for leg in legs:
            if not leg.stopped:
                leg.top = nlev * dy
        return legs

    legs = track({})
    # A leg that stopped much lower than its partner (often a lifted, bent leg) is followed up to the partner's height.
    force = {}
    for a, b in ((0, 1), (2, 3)):
        ta, tb = legs[a].top, legs[b].top
        if abs(ta - tb) > PAIR_TOP_TOL * max(ta, tb):
            short, tall = (a, b) if ta < tb else (b, a)
            force[short] = (legs[tall].top, float(np.median([lv["area"] for lv in legs[tall].levels])) if legs[tall].levels else 0.0)
            print("  leg %s stopped at y = %.3f, its partner %s at y = %.3f: following %s again up to the partner's height"
                  % (legs[short].name, legs[short].top, legs[tall].name, legs[tall].top, legs[short].name))
    if force:
        legs = track(force)
    # A leg that still could not be followed (hidden behind the other, folded, or missing in the model) is placed
    # like its partner, moved to where its own foot was found: four leg chains with real weights, whatever happens.
    for a, b in ((0, 1), (2, 3)):
        for short, tall in ((legs[a], legs[b]), (legs[b], legs[a])):
            if len(tall.levels) >= MIN_LEVELS and not tall.borrowed and len(short.levels) < max(MIN_LEVELS, LEG_BORROW * len(tall.levels)):
                sx = int(round((short.seed[0] - tall.levels[0]["cx"]) / cell))
                sz = int(round((short.seed[1] - tall.levels[0]["cz"]) / cell))
                warn("leg %s could only be followed for %d slices (%s), its partner %s for %d: %s is PLACED like its partner, "
                     "moved to its own foot. Look at it in the rig-check picture" % (short.name, len(short.levels), short.why, tall.name, len(tall.levels), short.name))
                short.levels = [dict(lv, cx=lv["cx"] + sx * cell, cz=lv["cz"] + sz * cell, xmax=lv["xmax"] + sx * cell) for lv in tall.levels]
                short.masks = [shift_mask(m, sx, sz) for m in tall.masks]
                short.stopped, short.started, short.borrowed = True, True, True
                short.why = "placed like its partner %s" % tall.name
    for leg in legs:
        if not leg.stopped:
            warn("leg %s never joined the body below the height limit" % leg.name)
        if len(leg.levels) < MIN_LEVELS:
            fail("leg %s could only be followed for %d slices (%s)" % (leg.name, len(leg.levels), leg.why))
        leg.ys = np.array([lv["y"] for lv in leg.levels])
        leg.cxs = np.array([lv["cx"] for lv in leg.levels])
        leg.czs = np.array([lv["cz"] for lv in leg.levels])
        leg.bottom = leg.levels[0]["k"] * dy
        leg.top = (leg.levels[-1]["k"] + 1) * dy
        leg.length = leg.top - leg.bottom
        leg.r_top = float(np.sqrt(np.median([lv["area"] for lv in leg.levels[-3:]]) / np.pi))
        print("  leg %s: from y = %.3f to y = %.3f (%d slices, stopped because %s), radius at the top %.3f"
              % (leg.name, leg.bottom, leg.top, len(leg.levels), leg.why, leg.r_top))
        if leg.bottom > 0.02:
            print("  leg %s: its foot is %.3f above the ground in the model (a lifted foot); the walk puts it down" % (leg.name, leg.bottom))
    grid = {"cell": cell, "dy": dy, "x0": x0, "z0": z0, "nx": nx, "nz": nz}
    return legs, grid, H


def leg_membership(V, legs, grid):
    """For every corner: the number of the leg it belongs to, or -1 for the body."""
    n = len(V)
    ix = np.clip(((V[:, 0] - grid["x0"]) / grid["cell"]).astype(int), 0, grid["nx"] - 1)
    iz = np.clip(((V[:, 2] - grid["z0"]) / grid["cell"]).astype(int), 0, grid["nz"] - 1)
    lev = np.floor(V[:, 1] / grid["dy"]).astype(int)
    best = np.full(n, -1, dtype=int)
    best_d = np.full(n, np.inf)
    for i, leg in enumerate(legs):
        masks = np.stack(leg.masks)                       # (slices, nx, nz)
        r = lev - leg.levels[0]["k"]
        ok = (r >= 0) & (r < len(masks))
        inside = np.zeros(n, dtype=bool)
        inside[ok] = masks[r[ok], ix[ok], iz[ok]]
        d = np.hypot(V[:, 0] - np.interp(V[:, 1], leg.ys, leg.cxs), V[:, 2] - np.interp(V[:, 1], leg.ys, leg.czs))
        take = inside & (d < best_d)
        best[take] = i
        best_d[take] = d[take]
    return best


# ---------------------------------------------------------------- skeletons
def body_mid(P, x, ymin):
    """Middle height of the body at position x along it, ignoring anything below ymin (the legs)."""
    for half in (0.03, 0.06, 0.12, 0.25):
        ys = P[(np.abs(P[:, 0] - x) < half) & (P[:, 1] > ymin), 1]
        if len(ys) >= 10:
            return float((np.percentile(ys, 2) + np.percentile(ys, 98)) / 2.0), float(np.percentile(ys, 98))
    return None, None


def bone(name, parent, head, tail, side=0):
    return {"name": name, "parent": parent, "head": np.asarray(head, dtype=float), "tail": np.asarray(tail, dtype=float), "side": side}


def print_bones(bones):
    print("skeleton (head -> tail of every bone):")
    for n, b in enumerate(bones):
        print("  %2d %-9s parent %2d  %s -> %s" % (n, b["name"], b["parent"], np.round(b["head"], 3).tolist(), np.round(b["tail"], 3).tolist()))
        if float(np.linalg.norm(b["tail"] - b["head"])) < 0.01:
            warn("bone %s is very short" % b["name"])


def fit_quad_skeleton(P, legs, plan):
    for leg in legs:
        tx, tz = float(leg.cxs[-3:].mean()), float(leg.czs[-3:].mean())
        _, back = body_mid(P, tx, leg.top)
        rise = max((back - leg.top) if back is not None else 0.0, 0.02)       # body thickness above the leg top
        leg.z = plan == "hopper" and not leg.front
        if leg.z:
            knee_y = leg.bottom + Z_KNEE_FRAC * leg.length
            ankle_y = leg.bottom + Z_HOCK_FRAC * leg.length
            hip_y = max(HIND_HIP_HEIGHT * (leg.top + rise), leg.top + HIND_HIP_MIN_RISE * rise)
            hip_y = min(hip_y, leg.top + HIP_BODY_LIMIT * rise)
            hip_x = tx - HIND_HIP_BACK * (hip_y - knee_y)
            toe_x = float(leg.cxs[0] + 0.6 * max(leg.levels[0]["xmax"] - leg.cxs[0], 0.0))
            toe_z = float(leg.czs[0])
        else:
            hip_y = max(min(leg.top + HIP_INSET * leg.length, leg.top + HIP_BODY_LIMIT * rise), leg.top + 0.02)
            hip_x = tx
            ankle_y = leg.bottom + ANKLE_FRAC * leg.length
            knee_y = (hip_y + ankle_y) / 2.0
            toe_x = toe_z = None
        leg.hip = np.array([hip_x, hip_y, tz])
        leg.knee = np.array([float(np.interp(knee_y, leg.ys, leg.cxs)), knee_y, float(np.interp(knee_y, leg.ys, leg.czs))])
        leg.ankle = np.array([float(np.interp(ankle_y, leg.ys, leg.cxs)), ankle_y, float(np.interp(ankle_y, leg.ys, leg.czs))])
        if toe_x is None:
            foot_levels = [lv for lv in leg.levels if lv["y"] <= ankle_y] or leg.levels[:1]
            toe_x, toe_z = max(max(lv["xmax"] for lv in foot_levels), leg.ankle[0] + 0.02), leg.ankle[2]
        leg.toe = np.array([toe_x, leg.bottom, toe_z])
    zc = float(np.mean([leg.hip[2] for leg in legs]))
    x_front = float(np.mean([legs[0].hip[0], legs[1].hip[0]]))
    x_hind = float(np.mean([legs[2].hip[0], legs[3].hip[0]]))
    top_front = float(np.mean([legs[0].top, legs[1].top]))
    top_hind = float(np.mean([legs[2].top, legs[3].top]))
    if x_front - x_hind < 0.1:
        fail("shoulders (x = %.3f) and hips (x = %.3f) are too close together" % (x_front, x_hind))
    x_nose = float(np.percentile(P[:, 0], 99.5))
    r_front = float(np.mean([legs[0].r_top, legs[1].r_top]))
    x_neck = min(x_front + r_front, x_front + 0.5 * (x_nose - x_front))
    x_head = x_neck + NECK_SHARE * (x_nose - x_neck)

    def point(x, ymin, what):
        y, _ = body_mid(P, x, ymin)
        if y is None:
            fail("could not measure the body at x = %.3f (%s)" % (x, what))
        return np.array([x, y, zc])

    def lerp(a, b, t):
        return a + (b - a) * t

    # ahead of the front legs only the head is left, so less has to be ignored below it
    x_clear = max(float(leg.cxs.max()) + leg.r_top for leg in legs[:2]) + 0.01

    def floor_at(x):
        return top_front if x <= x_clear else 0.3 * top_front

    pelvis = point(x_hind, top_hind, "pelvis")
    s1 = point(lerp(x_hind, x_front, 1 / 3), lerp(top_hind, top_front, 1 / 3), "spine start")
    s2 = point(lerp(x_hind, x_front, 2 / 3), lerp(top_hind, top_front, 2 / 3), "spine end")
    neck0 = point(x_neck, top_front, "neck start")
    head0 = point(x_head, floor_at(x_head), "head start")
    nose = point(x_nose - 0.02, floor_at(x_nose - 0.02), "nose")
    nose[0] = x_nose
    bones = [bone("pelvis", -1, pelvis, s1), bone("spine", 0, s1, s2), bone("chest", 1, s2, neck0),
             bone("neck", 2, neck0, head0), bone("head", 3, head0, nose)]
    for leg in legs:
        base = len(bones)
        leg.bones = [base, base + 1, base + 2]
        leg.parent = 2 if leg.front else 0
        bones.append(bone(leg.name + "_upper", leg.parent, leg.hip, leg.knee, leg.side))
        bones.append(bone(leg.name + "_lower", base, leg.knee, leg.ankle, leg.side))
        bones.append(bone(leg.name + "_foot", base + 1, leg.ankle, leg.toe, leg.side))
    return bones, zc


def frog_skeleton(P):
    """Frog joints by fixed shares of the model's box (see FROG_BODY and FROG_LIMB)."""
    H = float(P[:, 1].max())
    hw = float(np.percentile(np.abs(P[:, 2]), 99.5))
    central = P[np.abs(P[:, 2]) < 0.3 * hw]

    def mid(name):
        x, share = FROG_BODY[name]
        y, _ = body_mid(central, x, 0.0) if len(central) else (None, None)
        if y is None:
            y = share * H
        return np.array([x, y, 0.0])

    def limb(name, s):
        x, ys, zs = FROG_LIMB[name]
        return np.array([x, ys * H, s * zs * hw])

    pelvis, middle, neck, snout = mid("pelvis"), mid("mid"), mid("neck"), mid("snout")
    snout[0] = float(np.percentile(P[:, 0], 99.5))
    bones = [bone("pelvis", -1, pelvis, middle), bone("spine", 0, middle, neck), bone("head", 1, neck, snout)]
    for s, tag in ((-1, "L"), (1, "R")):
        base = len(bones)
        bones.append(bone("A%s_upper" % tag, 1, limb("shoulder", s), limb("elbow", s), s))
        bones.append(bone("A%s_lower" % tag, base, limb("elbow", s), limb("wrist", s), s))
        bones.append(bone("A%s_hand" % tag, base + 1, limb("wrist", s), limb("fingers", s), s))
    for s, tag in ((-1, "L"), (1, "R")):
        base = len(bones)
        bones.append(bone("L%s_thigh" % tag, 0, limb("hip", s), limb("knee", s), s))
        bones.append(bone("L%s_shin" % tag, base, limb("knee", s), limb("ankle", s), s))
        bones.append(bone("L%s_foot" % tag, base + 1, limb("ankle", s), limb("toes", s), s))
    print("frog: height %.3f, half width %.3f; joints placed by shares of the box (not found on the mesh)" % (H, hw))
    return bones, {"H": H, "hw": hw}


def frog_weights(V, bones, info):
    H, hw = info["H"], info["hw"]
    n = len(V)
    d2 = np.stack([seg_dist2(V, b["head"], b["tail"]) for b in bones], axis=1)
    x, yh, az = V[:, 0], V[:, 1] / H, np.abs(V[:, 2]) / hw
    leg_gate = smoothstep(FROG_LEG_Z0, FROG_LEG_Z1, az) * (1.0 - smoothstep(FROG_LEG_X0, FROG_LEG_X1, x))
    arm_gate = (1.0 - smoothstep(FROG_ARM_Y0, FROG_ARM_Y1, yh)) * smoothstep(FROG_ARM_X0, FROG_ARM_X1, x) * smoothstep(FROG_ARM_Z0, FROG_ARM_Z1, az)
    total = leg_gate + arm_gate
    over = total > 1.0
    leg_gate[over] /= total[over]
    arm_gate[over] /= total[over]
    W = np.zeros((n, len(bones)))
    W[:, :3] = soft_share(d2[:, :3], FROG_BODY_SIGMA) * (1.0 - leg_gate - arm_gate)[:, None]
    for base, gate in ((3, arm_gate), (6, arm_gate), (9, leg_gate), (12, leg_gate)):
        cols = [base, base + 1, base + 2]
        on = V[:, 2] * bones[base]["side"] > 0
        W[np.ix_(on, cols)] = soft_share(d2[np.ix_(on, cols)], FROG_LIMB_SIGMA) * gate[on, None]
    lost = W.sum(1) < 1e-6                                    # exactly on the midline: give them to the body
    W[np.ix_(lost, [0, 1, 2])] = soft_share(d2[np.ix_(lost, [0, 1, 2])], FROG_BODY_SIGMA)
    return W


def geodesic(mask, seeds, limit=600):
    """Steps needed to reach every cube of `mask` from the `seeds`, moving only through the mask (-1 = cannot be reached)."""
    dist = np.full(mask.shape, -1, dtype=np.int32)
    reached = seeds & mask
    dist[reached] = 0
    frontier = reached
    all_ways = np.ones((3, 3, 3), dtype=bool)
    for step in range(1, limit):
        grow = ndimage.binary_dilation(frontier, structure=all_ways) & mask & ~reached
        if not grow.any():
            break
        dist[grow] = step
        reached = reached | grow
        frontier = grow
    return dist


def frog_find(P):
    """Finds the frog's body and four limbs on the mesh itself. Returns (bones, info), or None if that fails.

    The model is filled with small cubes. Everything fatter than FROG_OPEN_R is body; thin pieces that stick
    out of it are limbs. On each side the limb cubes are shared between the arm and the hind leg by which of
    the two places where they join the body (shoulder, hip) is nearer when travelling through the limb. Each
    limb's centre line is followed outward from the body and broken at its two sharpest bends, which gives
    three bones that lie inside the folded limb.
    """
    cell = FROG_VOXEL
    lo = P.min(0) - 3 * cell
    idx = np.floor((P - lo) / cell).astype(int)
    shape = tuple(int(n) for n in idx.max(0) + 4)
    shell = np.zeros(shape, dtype=bool)
    shell[idx[:, 0], idx[:, 1], idx[:, 2]] = True
    solid = ndimage.binary_erosion(ndimage.binary_fill_holes(ndimage.binary_dilation(shell))) | shell
    print("frog: filled with %d cubes of %.3f (%d of them on the surface), grid %s" % (int(solid.sum()), cell, int(shell.sum()), shape))
    if solid.sum() < 1.5 * shell.sum():
        warn("the frog's surface has holes at this cube size, so its inside could not be filled")
        return None
    r = FROG_OPEN_R / cell
    depth = ndimage.distance_transform_edt(solid)
    print("frog: the fattest part is %.3f deep inside; parts thinner than %.3f (FROG_OPEN_R) count as limbs" % (float(depth.max()) * cell, FROG_OPEN_R))
    core = depth > r
    lab, count = ndimage.label(core, structure=np.ones((3, 3, 3), dtype=int))
    if count == 0:
        warn("the frog has no part fatter than %.3f" % FROG_OPEN_R)
        return None
    core = lab == (int(np.bincount(lab.ravel())[1:].argmax()) + 1)
    torso = solid & (ndimage.distance_transform_edt(~core) <= r + 0.5)
    thin = solid & ~torso
    lab, count = ndimage.label(thin, structure=np.ones((3, 3, 3), dtype=int))
    if count == 0:
        warn("no thin pieces were found on the frog")
        return None
    out = ndimage.distance_transform_edt(~torso)                       # how far outside the body, in cubes
    far = np.asarray(ndimage.maximum(out, labels=lab, index=np.arange(1, count + 1)))
    sizes = np.bincount(lab.ravel(), minlength=count + 1)[1:]
    good = (far * cell >= FROG_PROTRUDE) & (sizes >= FROG_MIN_LIMB)
    limb = np.isin(lab, np.nonzero(good)[0] + 1)
    print("frog: body %d cubes, thin pieces %d (%d of them count as limb, %d cubes)" % (int(torso.sum()), count, int(good.sum()), int(limb.sum())))
    ii = np.indices(shape)
    X, Y, Z = [(ii[a] + 0.5) * cell + lo[a] for a in range(3)]
    zc = float(Z[torso].mean())
    near_torso = ndimage.binary_dilation(torso, structure=np.ones((3, 3, 3), dtype=bool), iterations=2)
    # the body line, measured on the body cubes
    x0, x1 = float(np.percentile(X[torso], 1)), float(np.percentile(X[torso], 99))
    length = x1 - x0
    y_all = float(Y[torso].mean())

    def centre(x):
        sel = torso & (np.abs(X - x) < 0.04)
        return np.array([x, float(Y[sel].mean()) if int(sel.sum()) >= 5 else y_all, zc])

    pelvis, middle, neck = centre(x0 + 0.12 * length), centre(x0 + 0.42 * length), centre(x0 + 0.70 * length)
    snout = centre(x1 - 0.03)
    snout[0] = x1
    bones = [bone("pelvis", -1, pelvis, middle), bone("spine", 0, middle, neck), bone("head", 1, neck, snout)]

    # which limb cubes belong to which limb; a limb that cannot be told apart here is simply left out for now
    pieces = {}
    for s in (-1, 1):
        name = "left" if s < 0 else "right"
        side = limb & ((Z - zc) * s > 0)
        seeds = side & near_torso
        if int(seeds.sum()) < 6:
            warn("no limb joins the body on the frog's %s side" % name)
            continue
        # Separate patches where limb touches body: the one furthest forward is the shoulder, the one reaching
        # furthest back is the hind leg's. If there is only one patch, it is split in two along the body.
        patch, patches = ndimage.label(seeds, structure=np.ones((3, 3, 3), dtype=int))
        big = [k for k in range(1, patches + 1) if int((patch == k).sum()) >= 4]
        if len(big) >= 2:
            k_front = max(big, key=lambda k: float(X[patch == k].mean()))
            k_back = min([k for k in big if k != k_front], key=lambda k: float(X[patch == k].min()))
            seed_front, seed_back = patch == k_front, patch == k_back
        else:
            is_front, _, _ = two_means(X[seeds])
            seed_front = np.zeros(shape, dtype=bool)
            seed_back = np.zeros(shape, dtype=bool)
            seed_front[seeds] = is_front
            seed_back[seeds] = ~is_front
        front = back = None
        if seed_front.any() and seed_back.any() and float(X[seed_front].mean()) - float(X[seed_back].min()) >= FROG_MIN_ATTACH_GAP:
            print("  %s side: shoulder patch around x = %.3f, hip patch from x = %.3f" % (name, float(X[seed_front].mean()), float(X[seed_back].min())))
            g_front, g_back = geodesic(side, seed_front), geodesic(side, seed_back)
            front = (g_front >= 0) & ((g_back < 0) | (g_front <= g_back))
            back = (g_back >= 0) & ~front
        elif float(X[seeds].mean()) > x0 + 0.5 * length:
            print("  %s side: only one place where a limb joins the body (around x = %.3f, in the front half): taken as the arm" % (name, float(X[seeds].mean())))
            g_front = geodesic(side, seeds)
            front = g_front >= 0
        else:
            print("  %s side: only one place where a limb joins the body (around x = %.3f, in the back half): taken as the hind leg" % (name, float(X[seeds].mean())))
            seed_back = seeds
            g_back = geodesic(side, seeds)
            back = g_back >= 0
        if front is not None:
            pieces[(s, True)] = (front, g_front)
        if back is not None:
            # A folded thigh lies against the flank, so the leg touches the body along its whole length; the leg
            # really joins the body at the rear end of that patch, the hip. Places along the leg are counted from there.
            hip_seed = seed_back & back & (X <= float(X[seed_back].min()) + FROG_HIP_SPAN)
            g_leg = geodesic(back, hip_seed) if hip_seed.any() else g_back
            g_leg[back & (g_leg < 0)] = max(int(g_leg.max()), 0)        # parts cut off from the hip count as the far end
            pieces[(s, False)] = (back, g_leg)

    def fit(tag, piece):
        """The centre line of one limb, broken at its two bends. None (with the reason printed) if it cannot be done."""
        if piece is None:
            print("  limb %s: not found (no cubes)" % tag)
            return None
        mask, g = piece
        cubes = int(mask.sum())
        if cubes < FROG_MIN_LIMB:
            print("  limb %s: not usable, too small (%d cubes)" % (tag, cubes))
            return None
        gv = g[mask].astype(float)
        reach = float(gv.max())
        if reach < FROG_MIN_STEPS:
            print("  limb %s: not usable, too short (%d cubes, %d steps = %.3f long)" % (tag, cubes, int(reach), reach * cell))
            return None
        pts = np.stack([X[mask], Y[mask], Z[mask]], axis=1)
        nb = int(min(FROG_BINS, reach + 1))
        edges = np.linspace(0.0, reach + 1e-6, nb + 1)
        which = np.clip(np.digitize(gv, edges) - 1, 0, nb - 1)
        cents, mids = [], []
        for k in range(nb):
            sel = which == k
            if int(sel.sum()) >= 3:
                cents.append(pts[sel].mean(0))
                mids.append((edges[k] + edges[k + 1]) / 2.0 / reach)
        m = len(cents)
        if m < 4:
            print("  limb %s: not usable, it could not be followed along its length (%d cubes)" % (tag, cubes))
            return None
        cents = np.array(cents)
        best = None
        for i in range(1, m - 2):                                       # try every pair of places for the two bends
            for j in range(i + 1, m - 1):
                err = float(seg_dist2(cents[:i + 1], cents[0], cents[i]).sum() + seg_dist2(cents[i:j + 1], cents[i], cents[j]).sum()
                            + seg_dist2(cents[j:], cents[j], cents[m - 1]).sum())
                if best is None or err < best[0]:
                    best = (err, i, j)
        _, i, j = best
        joints = np.array([cents[0], cents[i], cents[j], cents[m - 1]])
        d2 = np.stack([seg_dist2(pts, joints[k], joints[k + 1]) for k in range(3)], axis=1).min(1)
        radius = float(np.clip(np.percentile(np.sqrt(d2), 90), FROG_MIRROR_R_MIN, FROG_MIRROR_R_MAX))
        bone_len = float(sum(np.linalg.norm(joints[k + 1] - joints[k]) for k in range(3)))
        print("  limb %s: found, %d cubes, %d steps = %.3f long through the limb (bones add up to %.3f), bends at %.2f and %.2f of its length"
              % (tag, cubes, int(reach), reach * cell, bone_len, mids[i], mids[j]))
        return {"mask": mask, "along": gv / reach, "joints": joints, "j1": float(mids[i]), "j2": float(mids[j]), "radius": radius,
                "length": reach * cell, "tag": tag}

    plan = [((-1, True), "AL", ("upper", "lower", "hand"), 1), ((1, True), "AR", ("upper", "lower", "hand"), 1),
            ((-1, False), "LL", ("thigh", "shin", "foot"), 0), ((1, False), "LR", ("thigh", "shin", "foot"), 0)]
    fits = {tag: fit(tag, pieces.get(key)) for key, tag, _, _ in plan}
    n_found = sum(1 for ft in fits.values() if ft is not None)
    if n_found < 2:
        warn("only %d of the frog's four limbs could be found on the mesh" % n_found)
        return None

    label = np.full(shape, -1, dtype=np.int8)
    label[solid] = 0                                                    # body, and anything thin that is not a limb
    along = np.zeros(shape, dtype=np.float32)                           # place along the limb, 0 at the body .. 1 at the tip
    limbs, status, later, guess = [], [], [], None
    for number, (key, tag, parts, parent) in enumerate(plan, start=1):
        s = key[0]
        partner = tag[0] + ("R" if tag[1] == "L" else "L")
        ft = fits[tag]
        if ft is not None:
            joints, how = ft["joints"], "found"
        elif fits[partner] is not None:
            # the same limb on the other side, mirrored across the middle of the body
            joints = fits[partner]["joints"].copy()
            joints[:, 2] = 2.0 * zc - joints[:, 2]
            how = "mirrored from " + partner
        else:
            if guess is None:
                guess = {b["name"]: b for b in frog_skeleton(P)[0]}
            names = ["%s_%s" % (tag, part) for part in parts]
            joints = np.array([guess[names[0]]["head"], guess[names[1]]["head"], guess[names[2]]["head"], guess[names[2]]["tail"]])
            how = "guessed from the model's box"
        base = len(bones)
        bones.append(bone("%s_%s" % (tag, parts[0]), parent, joints[0], joints[1], s))
        bones.append(bone("%s_%s" % (tag, parts[1]), base, joints[1], joints[2], s))
        bones.append(bone("%s_%s" % (tag, parts[2]), base + 1, joints[2], joints[3], s))
        lens = np.array([max(float(np.linalg.norm(joints[k + 1] - joints[k])), 1e-9) for k in range(3)])
        if ft is not None:
            label[ft["mask"]] = number
            along[ft["mask"]] = ft["along"].astype(np.float32)
            j1, j2 = ft["j1"], ft["j2"]
        else:
            j1, j2 = float(lens[0] / lens.sum()), float((lens[0] + lens[1]) / lens.sum())
            radius = fits[partner]["radius"] if fits[partner] is not None else FROG_MIRROR_R_MIN
            later.append((number, tag, joints, lens, s, radius))
        limbs.append({"tag": tag, "base": base, "parent": parent, "j1": j1, "j2": j2, "root": joints[0], "how": how})
        status.append("%s %s" % (tag, how))
    # A limb that was not found gets the cubes near its bones: on its own side, outside the fat core of the
    # body, and not already part of a limb that was found. Places along it are measured along its bones.
    for number, tag, joints, lens, s, radius in later:
        cand = solid & ~core & (label == 0) & ((Z - zc) * s > 0)
        where = np.nonzero(cand)
        pts = np.stack([X[where], Y[where], Z[where]], axis=1)
        d2s, places = [], []
        start = 0.0
        for k in range(3):
            a, ab = joints[k], joints[k + 1] - joints[k]
            t = np.clip(((pts - a) @ ab) / max(float(ab @ ab), 1e-12), 0.0, 1.0)
            d2s.append(((pts - (a + t[:, None] * ab)) ** 2).sum(1))
            places.append((start + t * lens[k]) / lens.sum())
            start += lens[k]
        d2s, places = np.stack(d2s, axis=1), np.stack(places, axis=1)
        nearest_seg = d2s.argmin(1)
        rows = np.arange(len(pts))
        take = d2s[rows, nearest_seg] <= radius * radius
        picked = tuple(w[take] for w in where)
        label[picked] = number
        along[picked] = places[rows, nearest_seg][take].astype(np.float32)
        print("  limb %s: given %d cubes within %.3f of its bones" % (tag, int(take.sum()), radius))
    # for any place in the grid: the nearest cube that has a label (corners of the light mesh can fall just outside)
    nearest = ndimage.distance_transform_edt(label < 0, return_distances=False, return_indices=True)
    print("frog limbs: " + ", ".join(status))
    if n_found < 4:
        warn("not all of the frog's limbs were found on the mesh: " + ", ".join(status))
    return bones, {"found": True, "cell": cell, "lo": lo, "shape": shape, "label": label, "along": along, "nearest": nearest, "limbs": limbs}


def frog_found_weights(V, bones, info):
    """Weights for a frog whose limbs were found: a limb corner follows only its own limb's bones, chosen by
    how far along the limb it is; body corners follow the body bones."""
    n, nb = len(V), len(bones)
    shape = np.array(info["shape"])
    idx = np.clip(np.floor((V - info["lo"]) / info["cell"]).astype(int), 0, shape - 1)
    src = info["nearest"][:, idx[:, 0], idx[:, 1], idx[:, 2]]             # (3, n)
    lab = info["label"][src[0], src[1], src[2]].astype(int)
    u = info["along"][src[0], src[1], src[2]].astype(float)
    d2 = np.stack([seg_dist2(V, b["head"], b["tail"]) for b in bones[:3]], axis=1)
    W = np.zeros((n, nb))
    W[:, :3] = soft_share(d2, FROG_BODY_SIGMA)
    forbid = np.zeros((n, nb), dtype=bool)
    keep = np.zeros(n)
    half = FROG_JOINT_BLEND / 2.0
    for number, limb in enumerate(info["limbs"], start=1):
        on = lab == number
        cols = [limb["base"], limb["base"] + 1, limb["base"] + 2]
        uu = u[on]
        first = 1.0 - smoothstep(limb["j1"] - half, limb["j1"] + half, uu)
        last = smoothstep(limb["j2"] - half, limb["j2"] + half, uu)
        middle = np.clip(1.0 - first - last, 0.0, 1.0)
        hold = FROG_COLLAR_MIN + (1.0 - FROG_COLLAR_MIN) * smoothstep(0.0, FROG_COLLAR, uu)
        rows = np.zeros((int(on.sum()), nb))
        rows[:, cols[0]], rows[:, cols[1]], rows[:, cols[2]] = first * hold, middle * hold, last * hold
        rows[:, limb["parent"]] = np.clip(1.0 - (first + middle + last) * hold, 0.0, 1.0)
        W[on] = rows
        keep[on] = FROG_LIMB_KEEP
        allowed = np.zeros(nb, dtype=bool)
        allowed[cols + [limb["parent"]]] = True
        forbid[np.ix_(on, ~allowed)] = True
        # body corners only follow this limb close to where it joins the body
        away = (lab == 0) & (np.linalg.norm(V - limb["root"], axis=1) > FROG_COLLAR_R)
        forbid[np.ix_(away, cols)] = True
        # ...and corners of the other limbs never do
        forbid[np.ix_((lab > 0) & ~on, cols)] = True
        print("  limb %s: %d corners" % (limb["tag"], int(on.sum())))
    return W, forbid, keep


def bat_skeleton(P):
    """Bat: the body's width and the wing tips are measured; joints sit at fixed shares of the wing length."""
    az = np.abs(P[:, 2])
    half = float(np.percentile(az, 99.9))
    edges = np.linspace(0.0, half, 41)
    thick = np.zeros(40)
    for n in range(40):
        ys = P[(az >= edges[n]) & (az < edges[n + 1]), 1]
        if len(ys) >= 10:
            thick[n] = np.percentile(ys, 98) - np.percentile(ys, 2)
    centre = float(thick[:3].max())
    thin = np.nonzero(thick < BAT_BODY_THIN * centre)[0]
    bw = BAT_BODY_STRIP * half                                          # the body: a fixed share of the half span either side of the mirror plane
    body = P[az < bw]
    if len(body) < 50:
        fail("the bat's body could not be found between its wings")
    bx0, bx1 = float(np.percentile(body[:, 0], 0.5)), float(np.percentile(body[:, 0], 99.5))
    length, by = bx1 - bx0, float(np.median(body[:, 1]))
    print("bat: half span %.3f, body half width %.3f (thickness in the middle %.3f), body from x = %.3f to %.3f" % (half, bw, centre, bx0, bx1))

    def centre_at(x):
        ys = body[np.abs(body[:, 0] - x) < 0.05, 1]
        return np.array([x, float(np.median(ys)) if len(ys) >= 5 else by, 0.0])

    chest = centre_at(bx0 + 0.68 * length)
    bones = [bone("body", -1, centre_at(bx0 + 0.2 * length), chest), bone("head", 0, chest, centre_at(bx1))]
    feet, spans = [], {}
    for s, tag in ((-1, "L"), (1, "R")):
        zs = P[:, 2] * s
        tip = float(np.percentile(zs, 99.8))
        span = tip - bw
        spans[s] = span
        if span < 0.1:
            fail("the bat's %s wing is too short to rig (%.3f)" % ("left" if s < 0 else "right", span))

        def slab(share, pct, zs=zs, span=span, s=s):
            where = bw + share * span
            sel = np.abs(zs - where) < 0.04 * span
            if int(sel.sum()) < 10:
                sel = np.abs(zs - where) < 0.12 * span
            if int(sel.sum()) < 3:
                fail("no wing surface found %.0f%% of the way along the wing" % (share * 100))
            return np.array([float(np.percentile(P[sel, 0], pct)), float(np.median(P[sel, 1])), s * where])

        shoulder = slab(0.0, 85)
        shoulder[2] = s * 0.8 * bw
        elbow, wrist, end = slab(BAT_ELBOW, 65), slab(BAT_WRIST, 90), slab(0.97, 50)
        base = len(bones)
        bones.append(bone("W%s_arm" % tag, 0, shoulder, elbow, s))
        bones.append(bone("W%s_fore" % tag, base, elbow, wrist, s))
        bones.append(bone("W%s_hand" % tag, base + 1, wrist, end, s))
        print("  wing %s: tip at z = %.3f, wing length %.3f" % (tag, s * tip, span))
        sel = (P[:, 0] < bx0 + 0.12 * length) & (zs > 0) & (zs < 1.3 * bw)
        hip = centre_at(bx0 + 0.2 * length)
        hip[2] = s * 0.45 * bw
        foot = np.array([float(np.percentile(P[sel, 0], 5)), float(np.median(P[sel, 1])), s * float(np.median(zs[sel]))]) if int(sel.sum()) >= 10 \
            else np.array([bx0, by, s * 0.5 * bw])
        feet.append((tag, s, hip, foot))
    for tag, s, hip, foot in feet:
        bones.append(bone("L%s_leg" % tag, 0, hip, foot, s))
    return bones, {"bw": bw, "half": half, "span": spans, "bx0": bx0, "length": length}


def bat_weights(V, bones, info):
    """Bat: each wing is cut along its span into three bands (arm, forearm, hand) at the same shares of the
    wing length where the elbow and wrist were put, measured from the body's edge on each side separately.
    The membrane between body and arm follows the arm. The legs only get the two small spikes at the tail."""
    bw = info["bw"]
    n = len(V)
    d2 = np.stack([seg_dist2(V, b["head"], b["tail"]) for b in bones], axis=1)
    wing = smoothstep(BAT_WING_IN * bw, BAT_WING_OUT * bw, np.abs(V[:, 2]))
    W = np.zeros((n, len(bones)))
    leg_total = np.zeros(n)
    tail_end = 1.0 - smoothstep(info["bx0"] + 0.06 * info["length"], info["bx0"] + 0.14 * info["length"], V[:, 0])
    for idx in (8, 9):
        b = bones[idx]
        on = V[:, 2] * b["side"] > 0
        near = 1.0 - smoothstep(0.3 * bw, 0.7 * bw, np.sqrt(d2[:, idx]))
        W[:, idx] = near * tail_end * on * (1.0 - wing)
        leg_total += W[:, idx]
    half = BAT_JOINT_BLEND / 2.0
    for base in (2, 5):
        s = bones[base]["side"]
        on = V[:, 2] * s > 0
        u = (V[on, 2] * s - bw) / max(info["span"][s], 1e-9)             # 0 at the body's edge .. 1 at the wing tip
        arm = 1.0 - smoothstep(BAT_ELBOW - half, BAT_ELBOW + half, u)
        hand = smoothstep(BAT_WRIST - half, BAT_WRIST + half, u)
        fore = np.clip(1.0 - arm - hand, 0.0, 1.0)
        W[np.ix_(on, [base, base + 1, base + 2])] = np.stack([arm, fore, hand], axis=1) * wing[on, None]
        print("  wing %s: corners mostly following arm %d, forearm %d, hand %d" % ("L" if s < 0 else "R",
              int(((arm > 0.5) & (wing[on] > 0.5)).sum()), int(((fore > 0.5) & (wing[on] > 0.5)).sum()), int(((hand > 0.5) & (wing[on] > 0.5)).sum())))
    W[:, :2] = soft_share(d2[:, :2], BAT_BODY_SIGMA) * np.clip(1.0 - wing - leg_total, 0.0, 1.0)[:, None]
    lost = W.sum(1) < 1e-6
    W[np.ix_(lost, [0, 1])] = soft_share(d2[np.ix_(lost, [0, 1])], BAT_BODY_SIGMA)
    return W


# ---------------------------------------------------------------- bone weights
def seg_dist2(V, a, b):
    ab = b - a
    t = np.clip(((V - a) @ ab) / max(float(ab @ ab), 1e-12), 0.0, 1.0)
    return (((V - (a + t[:, None] * ab)) ** 2).sum(1))


def soft_share(d2, sigma):
    """Turns squared distances to a few bones (one column each) into shares that add up to 1."""
    w = np.exp(-(d2 - d2.min(1, keepdims=True)) / (2.0 * sigma * sigma))
    return w / w.sum(1, keepdims=True)


def quad_weights(V, bones, legs, grid, zc):
    """Returns (weights before smoothing, entries that must stay zero, leg number of every corner)."""
    n, nb = len(V), len(bones)
    d2 = np.stack([seg_dist2(V, b["head"], b["tail"]) for b in bones], axis=1)      # (n, nb)
    member = leg_membership(V, legs, grid)
    y = V[:, 1]
    share = np.zeros((n, len(legs)))
    forbid = np.zeros((n, nb), dtype=bool)
    for i, leg in enumerate(legs):
        across = (V[:, 2] - zc) * leg.side                    # how far on this leg's side of the midline
        side_gate = smoothstep(0.0, SIDE_RAMP * max(abs(leg.hip[2] - zc), 1e-3), across)
        if leg.both:                                          # a pair of legs side by side moving as one: it has no side
            across, side_gate = np.ones(n), np.ones(n)
        if leg.z:
            # the thigh: body surface near the hip-to-knee bone follows it, fading out with distance and above the hip
            radius = leg.r_top * THIGH_PAD
            around = 1.0 - smoothstep(radius, radius * RADIUS_FADE, np.sqrt(d2[:, leg.bones[0]]))
            above = 1.0 - smoothstep(leg.hip[1], leg.hip[1] + radius, y)
            on_body = THIGH_SHARE * around * above * (y >= leg.knee[1])
            on_leg = 1.0 - (1.0 - THIGH_SHARE) * smoothstep(leg.top - TOP_BLEND * leg.length, leg.top, y)
            s = np.where(member == i, on_leg, np.where(member < 0, on_body * side_gate, 0.0))
        else:
            up = 1.0 - smoothstep(leg.top - TOP_BLEND * leg.length, leg.hip[1], y)       # 1 on the leg, 0 at hip height
            rho = np.hypot(V[:, 0] - leg.hip[0], V[:, 2] - leg.hip[2])
            radius = leg.r_top * RADIUS_PAD
            around = 1.0 - smoothstep(radius, radius * RADIUS_FADE, rho)
            s = np.where(member == i, up, np.where((member < 0) & (y >= leg.top), up * around * side_gate, 0.0))
        share[:, i] = s
        # after smoothing, a leg must still not move corners of another leg, nor corners across the midline
        for j, other in enumerate(legs):
            if j != i:
                forbid[np.ix_(member == i, other.bones)] = True
        forbid[np.ix_((across <= 0) & (member != i), leg.bones)] = True
    total = share.sum(1)
    over = total > 1.0
    share[over] /= total[over, None]
    W = np.zeros((n, nb))
    body = list(range(5))
    W[:, body] = soft_share(d2[:, body], BODY_SIGMA) * (1.0 - share.sum(1))[:, None]
    keep = np.zeros(n)                                         # share of these unsmoothed weights a corner keeps later
    for i, leg in enumerate(legs):
        sigma = (Z_LEG_SIGMA_FRAC if leg.z else LEG_SIGMA_FRAC) * (leg.hip[1] - leg.bottom)
        if not leg.z:
            sigma = max(sigma, LEG_SIGMA_MIN)
        W[:, leg.bones] = soft_share(d2[:, leg.bones], sigma) * share[:, [i]]
        keep[member == i] = Z_LEG_KEEP if leg.z else LEG_KEEP
    return W, forbid, member, keep


def side_forbid(V, bones):
    """Frog and bat: a limb of one side never moves corners on the other side."""
    forbid = np.zeros((len(V), len(bones)), dtype=bool)
    for n, b in enumerate(bones):
        if b["side"]:
            forbid[V[:, 2] * b["side"] < 0, n] = True
    return forbid


def finish_weights(W, F, forbid, keep=None, rounds=SMOOTH_ROUNDS):
    """Smooths the weights over mesh neighbours and packs the four strongest bones of every corner into bytes.
    keep: for every corner, the share of its unsmoothed weights it keeps (stiff limbs keep most of them)."""
    n = len(W)
    raw = W.copy()
    ei = F[:, [0, 1, 2, 1, 2, 0]].ravel()
    ej = F[:, [1, 2, 0, 0, 1, 2]].ravel()
    A = coo_matrix((np.ones(len(ei)), (ei, ej)), shape=(n, n)).tocsr()
    A.data[:] = 1.0
    deg = np.maximum(np.asarray(A.sum(1)).ravel(), 1.0)
    for _ in range(rounds):
        W = (1.0 - SMOOTH_MIX) * W + SMOOTH_MIX * np.asarray(A @ W) / deg[:, None]
    if keep is not None:
        W = keep[:, None] * raw + (1.0 - keep)[:, None] * W
    W[forbid] = 0.0
    rows = W.sum(1, keepdims=True)
    empty = rows[:, 0] <= 1e-9
    if empty.any():
        warn("%d corners ended up with no bone: given to the root bone" % int(empty.sum()))
        W[empty, 0] = 1.0
        rows = W.sum(1, keepdims=True)
    W = W / rows
    order = np.argsort(-W, axis=1)[:, :4]
    w4 = np.take_along_axis(W, order, axis=1)
    w4 = w4 / w4.sum(1, keepdims=True)
    q = np.floor(w4 * 255.0 + 0.5).astype(np.int64)
    q[:, 0] += 255 - q.sum(1)                              # the strongest bone takes the rounding error
    if q.min() < 0 or q.max() > 255 or not (q.sum(1) == 255).all():
        fail("weights could not be packed into bytes")
    # how sharp is the worst seam between neighbouring corners (1 = a tear, small = soft)
    step = 0.5 * np.abs(W[F[:, 0]] - W[F[:, 1]]).sum(1)
    print("weights: biggest change between neighbouring corners %.3f (99%% of them under %.3f)" % (float(step.max()), float(np.percentile(step, 99))))
    return order.astype(np.uint8), q.astype(np.uint8)


# ---------------------------------------------------------------- tail, ears and head: making the resting shape right
def mid_extent(z):
    return float((np.percentile(z, 5) + np.percentile(z, 95)) / 2.0)


def tail_bend(P, legs, grid):
    """Measures how the part behind the hips (the tail) leaves the body's mid-plane. Returns None if it does not,
    else what straighten() needs. The picture shows a tail from the side only, so a sideways bend is the model
    maker's guess; at rest the tail belongs in the mid-plane."""
    x_hip = min(legs[2].hip[0], legs[3].hip[0])
    x0 = x_hip - max(legs[2].r_top, legs[3].r_top)
    x_lo = float(P[:, 0].min())
    if x0 - x_lo < 4 * TAIL_BIN:
        return None
    body = P[leg_membership(P, legs, grid) < 0]
    ref = body[(np.abs(body[:, 0] - x_hip) < 0.04) & (body[:, 1] > max(legs[2].top, legs[3].top))]
    if len(ref) < 30:
        return None
    z_ref = mid_extent(ref[:, 2])
    count = int(np.ceil((x0 - x_lo) / TAIL_BIN))
    xs, dev, last = [], [], 0.0
    for j in range(count):
        sel = body[(body[:, 0] < x0 - j * TAIL_BIN) & (body[:, 0] >= x0 - (j + 1) * TAIL_BIN), 2]
        if len(sel) >= 30:
            last = mid_extent(sel) - z_ref
        xs.append(x0 - (j + 0.5) * TAIL_BIN)
        dev.append(last)
    dev = np.array([0.0] + dev)                                        # nothing is moved at the hips
    xs = np.array([x0] + xs)
    dev[1:-1] = 0.25 * dev[:-2] + 0.5 * dev[1:-1] + 0.25 * dev[2:]
    if float(np.abs(dev).max()) < TAIL_BEND_MIN:
        return None
    slope = np.gradient(dev, xs)
    thin = np.clip(1.0 / np.sqrt(1.0 + slope * slope), 0.5, 1.0)      # a slanting tail is cut slantwise: this keeps its thickness
    order = np.argsort(xs)
    return {"x0": float(x0), "zRef": float(z_ref), "xs": xs[order], "dev": dev[order], "thin": thin[order], "most": float(np.abs(dev).max())}


def straighten(q, bend, legs, grid, back=False):
    """Moves points (not those of the legs) so that the tail lies in the mid-plane; back=True undoes it."""
    if bend is None:
        return q
    q = np.array(q, dtype=float)
    x = q[:, 0]
    t = (1.0 - smoothstep(bend["x0"] - TAIL_RAMP, bend["x0"], x)) * (leg_membership(q, legs, grid) < 0)
    d, c = np.interp(x, bend["xs"], bend["dev"]), np.interp(x, bend["xs"], bend["thin"])
    a = 1.0 + t * (c - 1.0)
    b = t * (bend["zRef"] - (bend["zRef"] + d) * c)
    q[:, 2] = (q[:, 2] - b) / a if back else a * q[:, 2] + b
    return q


def head_turn(P, bones):
    """How many degrees the head is turned out of the body's line, seen from above (+ = toward the animal's right)."""
    x_neck, x_nose = float(bones[3]["head"][0]), float(bones[4]["tail"][0])
    base, tip = P[np.abs(P[:, 0] - x_neck) < 0.03], P[P[:, 0] > x_nose - 0.05]
    if len(base) < 30 or len(tip) < 30 or x_nose - x_neck < 0.05:
        return 0.0
    return float(np.degrees(np.arctan2(mid_extent(tip[:, 2]) - mid_extent(base[:, 2]), x_nose - 0.025 - x_neck)))


def split_ear_crest(V, F, C, bones):
    """The model maker sees one ear in a side view and often builds a single thin crest on the middle of the head.
    If there is one, it is flattened to a stump and two copies of it are set either side of the middle, leaning
    outward: two separate ears. Returns (V, F, C, a line for the log or None)."""
    x_neck, x_skull, x_nose = float(bones[3]["head"][0]), float(bones[4]["head"][0]), float(bones[4]["tail"][0])
    head = V[:, 0] >= x_neck - 0.5 * (x_nose - x_neck)                  # ears often stand behind the skull, over the neck
    skull = V[:, 0] >= x_skull
    if int(head.sum()) < 200 or int(skull.sum()) < 50:
        return V, F, C, None
    y, z = V[head, 1], V[head, 2]
    bins = 40
    edges = np.linspace(float(y.max()), float(np.percentile(y, 5)), bins + 1)       # from the top down
    width = np.zeros(bins)
    for k in range(bins):
        zz = z[(y <= edges[k]) & (y > edges[k + 1])]
        width[k] = float(np.percentile(zz, 98) - np.percentile(zz, 2)) if len(zz) >= 4 else 0.0
    full = float(np.percentile(V[skull, 2], 98) - np.percentile(V[skull, 2], 2))  # the head's width
    if full < 0.03:
        return V, F, C, None
    run = 0
    while run < bins and width[run] < EAR_THIN * full:
        run += 1
    tall = float(edges[0] - edges[run])
    if run >= bins - 3 or not (EAR_MIN_H * full <= tall <= EAR_MAX_H * full) or float(width[run:run + 3].max()) < 0.6 * full:
        return V, F, C, "ears: no single crest on the head (thin top part %.3f tall, head %.3f wide): nothing changed" % (tall, full)
    y_c = float(edges[run])
    crest = head & (V[:, 1] > y_c)
    zc_all = V[crest, 2]
    z_mid = mid_extent(zc_all)
    z_head = mid_extent(z[(y <= y_c) & (y > y_c - tall)]) if ((y <= y_c) & (y > y_c - tall)).sum() >= 4 else z_mid
    if abs(z_mid - z_head) > 0.2 * full or float(np.ptp(zc_all)) > 0.6 * full:
        return V, F, C, "ears: the thin top of the head is off the middle or slanted (an ear of one side, not a crest): nothing changed"
    inside = crest[F].all(1)
    if int(inside.sum()) < 8:
        return V, F, C, None
    idx = np.nonzero(crest)[0]
    where = np.full(len(V), -1, dtype=np.int64)
    xa, xb = float(V[idx, 0].min()), float(V[idx, 0].max())
    new_v, new_f, new_c = [V], [F], [C]
    base = len(V)
    for s in (1.0, -1.0):
        Q = V[idx].copy()
        rise = Q[:, 1] - y_c
        at = head & ~crest & (np.abs(V[:, 2] - (z_mid + s * EAR_APART * full)) < 0.08 * full) & (V[:, 0] >= xa) & (V[:, 0] <= xb)
        y_side = float(V[at, 1].max()) if at.any() else y_c - 0.3 * tall           # the top of the skull where the ear will stand
        Q[:, 2] = Q[:, 2] + s * EAR_APART * full + s * EAR_LEAN * rise
        Q[:, 1] = y_side - 0.15 * tall + rise                                       # its open foot is sunk into the skull
        where[idx] = base + np.arange(len(idx))
        new_v.append(Q)
        new_c.append(C[idx])
        new_f.append(where[F[inside]])
        base += len(idx)
    V = V.copy()
    V[idx, 1] = y_c + EAR_STUMP * (V[idx, 1] - y_c)
    new_v[0] = V
    return (np.vstack(new_v), np.vstack(new_f), np.vstack(new_c),
            "ears: ONE crest on the middle of the head (%.3f tall, %.3f wide at most; the head is %.3f wide) was split into two ears "
            "%.3f either side of the middle: %d corners and %d triangles added" % (tall, float(np.ptp(zc_all)), full, EAR_APART * full, 2 * len(idx), 2 * int(inside.sum())))


# ---------------------------------------------------------------- the rig-check picture
def bary_points(n=6):
    return [(i / n, j / n, 1.0 - i / n - j / n) for i in range(n + 1) for j in range(n + 1 - i)]


def surface_dots(V, F, cols):
    pts, out = [], []
    for w in bary_points():
        pts.append(V[F[:, 0]] * w[0] + V[F[:, 1]] * w[1] + V[F[:, 2]] * w[2])
        out.append(cols[F[:, int(np.argmax(w))]])
    return np.vstack(pts), np.vstack(out)


# view name -> (axis across, sign, axis up the picture, sign, axis toward the viewer)
VIEWS = [("side (head to the right)", 0, 1, 1, 1, 2), ("front (looking at the face)", 2, -1, 1, 1, 0), ("top (head to the right)", 0, 1, 2, -1, 1)]


def draw_tile(pts, cols, view, scale, centre):
    _, hax, hs, vax, vs, dax = view
    px = (TILE / 2 + (pts[:, hax] - centre[hax]) * hs * scale).astype(int)
    py = (TILE / 2 - (pts[:, vax] - centre[vax]) * vs * scale).astype(int)
    order = np.argsort(pts[:, dax])
    img = np.full((TILE, TILE, 3), (250, 250, 246), dtype=np.uint8)
    for dx in (0, 1):
        for dy in (0, 1):
            img[np.clip(py[order] + dy, 0, TILE - 1), np.clip(px[order] + dx, 0, TILE - 1)] = cols[order]
    return img


def rig_check(path, V, F, C, strongest, bones, legs, title):
    lo, hi = V.min(0), V.max(0)
    centre = (lo + hi) / 2
    scale = TILE * 0.84 / float((hi - lo).max())
    bone_cols = np.array(PALETTE, dtype=np.uint8)[strongest % len(PALETTE)]
    rows = []
    for cols in (bone_cols, np.clip(C, 0, 255).astype(np.uint8)):
        pts, pc = surface_dots(V, F, cols)
        rows.append(np.hstack([draw_tile(pts, pc, view, scale, centre) for view in VIEWS]))
    legend_h = 76
    sheet = np.vstack(rows + [np.full((legend_h, TILE * 3, 3), 255, dtype=np.uint8)])
    img = Image.fromarray(sheet)
    d = ImageDraw.Draw(img)

    def at(p, view, col, row):
        _, hax, hs, vax, vs, _ = view
        return (col * TILE + TILE / 2 + (p[hax] - centre[hax]) * hs * scale, row * TILE + TILE / 2 - (p[vax] - centre[vax]) * vs * scale)

    for row in (0, 1):
        for col, view in enumerate(VIEWS):
            d.text((col * TILE + 8, row * TILE + 6), view[0] + (" - strongest bone" if row == 0 else " - true colours"), fill=(40, 40, 40))
            if view[3] == 1:                                    # a view with "up" on the picture: mark the ground and leg tops
                a = at(np.array([lo[0], 0.0, lo[2]]), view, col, row)
                d.line([(col * TILE + 4, a[1]), (col * TILE + TILE - 4, a[1])], fill=(120, 170, 120), width=1)
                for leg in legs:
                    t = at(np.array([leg.hip[0], leg.top, leg.hip[2]]), view, col, row)
                    d.line([(t[0] - 12, t[1]), (t[0] + 12, t[1])], fill=(0, 0, 0), width=1)
            for n, b in enumerate(bones):
                p, q = at(b["head"], view, col, row), at(b["tail"], view, col, row)
                d.line([p, q], fill=(255, 255, 255), width=5)
                d.line([p, q], fill=((20, 20, 20) if row == 0 else PALETTE[n % len(PALETTE)]), width=2)
            for b in bones:
                p = at(b["head"], view, col, row)
                d.ellipse([p[0] - 4, p[1] - 4, p[0] + 4, p[1] + 4], fill=(255, 255, 255), outline=(0, 0, 0))
    y0 = TILE * 2 + 6
    d.text((8, y0), title + "   (short black dashes = where each leg joins the body, green line = the ground)", fill=(0, 0, 0))
    for n, b in enumerate(bones):
        x = 8 + (n % 9) * 172
        y = y0 + 18 + (n // 9) * 18
        d.rectangle([x, y, x + 12, y + 12], fill=PALETTE[n % len(PALETTE)], outline=(0, 0, 0))
        d.text((x + 18, y), "%d %s" % (n, b["name"]), fill=(0, 0, 0))
    img.save(path)


# ---------------------------------------------------------------- main
def main():
    if len(sys.argv) not in (5, 6, 7):
        fail("usage: python build3d.py <mesh.glb> <id> <plan> <out_dir> [<source picture.png> [<animal outline.png>]]")
    src, ident, plan, out_dir = sys.argv[1:5]
    picture_path = sys.argv[5] if len(sys.argv) > 5 else None
    mask_path = sys.argv[6] if len(sys.argv) > 6 else None
    if plan not in ("walker", "hopper", "frog", "bat"):
        fail("plan must be walker, hopper, frog or bat, not %r" % plan)
    if not ident or not all(ch.isalnum() or ch == "-" for ch in ident):
        fail("bad id %r" % ident)
    os.makedirs(out_dir, exist_ok=True)
    settings = {k: val for k, val in globals().items() if k.isupper() and isinstance(val, (int, float, tuple))}
    print("build3d %s (%s) from %s" % (ident, plan, src))
    print("versions: numpy %s, trimesh %s" % (np.__version__, trimesh.__version__))
    print("settings: " + ", ".join("%s=%s" % (k, val) for k, val in sorted(settings.items())))

    v, f, c = load_mesh(src)
    print("loaded: %d corners, %d triangles" % (len(v), len(f)))
    if len(v) < 500 or len(f) < 500:
        fail("the model is too small to be an animal")
    v, f, c = weld(v, f, c)
    v, f, c, pieces = largest_piece(v, f, c)
    print("kept: %d corners, %d triangles" % (len(v), len(f)))
    f, volume = face_outward(v, f)

    # extra points inside every triangle, so the shape tests below see a filled surface whatever the mesh density
    pts = dense_points(v, f)
    print("points used for measuring the shape: %d" % len(pts))
    quad = plan in ("walker", "hopper")
    rot, axes = detect_axes(pts, v, c) if quad else plan_axes(pts, plan, v, f, c)
    v, pts = v @ rot.T, pts @ rot.T
    lo, hi = v.min(0), v.max(0)
    length = float(hi[0] - lo[0])
    shift = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])
    v, pts = (v - shift) / length, (pts - shift) / length
    height = float(v[:, 1].max())
    side_shift = 0.0                                                   # extra sideways move applied after the frame was set (bat only)
    if plan == "bat":
        # left and right are measured from the plane about which the bat is most nearly its own mirror image
        zmid, gap_there, gap_mid = mirror_plane(pts)
        side_shift = zmid
        v[:, 2] -= zmid
        pts[:, 2] -= zmid
        print("bat: mirror plane %.3f to the side of the middle of the whole model (symmetry score %.1f%% there, %.1f%% at the middle); "
              "left and right are measured from it" % (zmid, gap_there * 100, gap_mid * 100))
    print("standard frame: length 1.000, height %.3f, width %.3f" % (height, np.ptp(v[:, 2])))

    legs, grid, zc, info = [], None, 0.0, None
    bend, turn, numbers = None, 0.0, {}
    if quad:
        legs, grid, height = find_legs(pts)
        bones, zc = fit_quad_skeleton(pts, legs, plan)
        # the tail at rest belongs in the body's mid-plane
        try:
            bend = tail_bend(pts, legs, grid) if os.environ.get("W3D_TAIL", "") != "0" else None
            if bend is not None:
                v, pts = straighten(v, bend, legs, grid), straighten(pts, bend, legs, grid)
                print("tail: behind the hips the model leaves the mid-plane by up to %.3f body lengths sideways: straightened, so the tail "
                      "rests in the mid-plane (the model is now %.3f wide)" % (bend["most"], np.ptp(v[:, 2])))
            else:
                print("tail: the part behind the hips stays within %.3f of the mid-plane: nothing to straighten" % TAIL_BEND_MIN)
        except Exception as err:  # noqa: BLE001  (a bent tail is better than no model)
            traceback.print_exc(file=sys.stdout)
            bend = None
            warn("the tail could not be checked (%s)" % err)
        # a head turned toward the camera cannot be painted from a side view: say so loudly
        turn = head_turn(pts, bones)
        print("head: turned %+.0f degrees out of the body's line, seen from above (+ = toward the animal's right)" % turn)
        if abs(turn) > HEAD_TURN_WARN:
            warn("%s: THE HEAD IS TURNED about %.0f degrees to the animal's %s in the model, so the source picture does not show it "
                 "in profile. The face cannot be painted properly from it (expect a smeared or doubled nose, and ears in the wrong place). "
                 "Make a new source picture of %s with the head in strict profile, looking straight ahead"
                 % (ident, abs(turn), "right" if turn > 0 else "left", ident))
    elif plan == "frog":
        found = frog_find(pts)
        if found is None:
            warn("FROG FALLBACK: the frog's limbs could not be found on the mesh, so joints are placed by fixed shares of its box. "
                 "Expect the limbs to smear when they move.")
            bones, info = frog_skeleton(pts)
        else:
            bones, info = found
    else:
        bones, info = bat_skeleton(pts)
    print_bones(bones)

    V, F, C, method = simplify(v, f, c, TARGET_TRIANGLES)
    if len(F) < 500:
        fail("lightening left only %d triangles" % len(F))
    if quad and os.environ.get("W3D_EARS", "") != "0":
        # two ears, not one crest (skipped when the head is turned: then the crest is not on the middle anyway)
        try:
            if abs(turn) > HEAD_TURN_WARN:
                print("ears: not looked at, because the head is turned")
            else:
                V, F, C, note = split_ear_crest(V, F, C, bones)
                if note:
                    print(note)
                numbers["earsSplit"] = bool(note and "was split" in note)
        except Exception as err:  # noqa: BLE001
            traceback.print_exc(file=sys.stdout)
            warn("the ears could not be checked (%s)" % err)
    F, _ = face_outward(V, F)
    N = corner_normals(V, F)
    print("lightened mesh: %d corners, %d triangles (%s)" % (len(V), len(F), method))

    keep, rounds = None, SMOOTH_ROUNDS
    if quad:
        W, forbid, member, keep = quad_weights(V, bones, legs, grid, zc)
        print("corners inside each leg: " + ", ".join("%s %d" % (leg.name, int((member == i).sum())) for i, leg in enumerate(legs)))
    elif plan == "frog" and info.get("found"):
        W, forbid, keep = frog_found_weights(V, bones, info)
        rounds = 1
    else:
        W = frog_weights(V, bones, info) if plan == "frog" else bat_weights(V, bones, info)
        forbid = side_forbid(V, bones)
    joints, weights = finish_weights(W, F, forbid, keep, rounds)
    if quad:
        # every walker needs four leg chains that really move corners
        led = [int(np.isin(joints[:, 0], leg.bones).sum()) for leg in legs]
        usual = float(np.median(led))
        weak = [leg.name for leg, count in zip(legs, led) if count < max(30.0, LEG_WEAK * usual)]
        found = [leg.name for leg, count in zip(legs, led) if not leg.borrowed and count >= max(30.0, LEG_WEAK * usual)]
        print("legs: corners led by each leg: " + ", ".join("%s %d%s%s" % (leg.name, count, " (a pair side by side)" if leg.both else "",
                                                                     " (placed like its partner)" if leg.borrowed else "") for leg, count in zip(legs, led)))
        for name in weak:
            warn("%s: LEG %s LEADS ALMOST NO CORNERS (%d; a typical leg here leads %d): it will barely move in the walk. "
                 "Look at the rig-check picture" % (ident, name, led[[leg.name for leg in legs].index(name)], usual))
        numbers.update({"legsFound": len(found), "legsWeak": weak, "legsInARow": bool(legs and legs[0].both),
                        "legsBorrowed": [leg.name for leg in legs if leg.borrowed]})

    # ---- the skin picture: the mesh is unwrapped and painted from the source picture (see skin3d.py)
    def to_raw(p):
        q = straighten(np.array(p, dtype=float), bend, legs, grid, back=True)   # the tail goes back to where the model maker put it
        q[:, 2] += side_shift
        return (q * length + shift) @ rot                              # undoes: standard = (raw @ rot.T - shift) / length

    skin = None
    try:
        mid_z = mirror_plane(pts)[0]
        print("skin: the animal's mid-plane is at z = %.3f" % mid_z)
        # room for the skin picture: the size limit less what the mesh and its description will take
        # (about 30 bytes a corner once some corners are doubled, 6 a triangle, and the description)
        room = SIZE_LIMIT - int(len(V) * SKIN_CORNER_GROWTH * 30 + len(F) * 6 + 16 * 1024)
        skin = skin3d.bake(V, F, N, v, c, pts, to_raw, rot, mid_z, picture_path, mask_path, out_dir, ident,
                           max(room, SKIN_MIN_ROOM), print, warn, lead=joints[:, 0].astype(int), bones=bones,
                           joints=joints, weights=weights)
    except Exception as err:  # noqa: BLE001  (a model with plain corner colours is better than no model)
        traceback.print_exc(file=sys.stdout)
        warn("the skin picture could not be made (%s): the model keeps its plain corner colours" % err)
    uv = None
    if skin is not None:
        remap = skin["remap"]
        V, N, C, joints, weights, F, uv = V[remap], N[remap], C[remap], joints[remap], weights[remap], skin["faces"], skin["uv"]
        print("skin: the model now has %d corners (some were doubled where two views of the skin picture meet)" % len(V))
    strongest = joints[:, 0].astype(int)
    per_bone = np.bincount(strongest, minlength=len(bones))
    print("corners led by each bone: " + ", ".join("%s %d" % (b["name"], per_bone[n]) for n, b in enumerate(bones)))

    # ---- write the files
    index_type = "uint16" if len(V) <= 65535 else "uint32"
    sections = [
        ("positions", "float32", 3, V.astype("<f4")),
        ("normals", "int8", 3, np.clip(np.round(N * 127.0), -127, 127).astype(np.int8)),
        ("colours", "uint8", 3, np.clip(np.round(C), 0, 255).astype(np.uint8)),
        ("joints", "uint8", 4, joints),
        ("weights", "uint8", 4, weights),
        ("indices", index_type, 3, F.astype("<u2" if index_type == "uint16" else "<u4")),
    ]
    if uv is not None:
        # where each corner sits in the skin picture: across and down, 0..65535 for the picture's full width / height
        sections.append(("uvs", "uint16", 2, np.clip(np.round(uv * 65535.0), 0, 65535).astype("<u2")))
    blob, layout = bytearray(), []
    for name, kind, comps, arr in sections:
        while len(blob) % 4:
            blob.append(0)
        arr = np.ascontiguousarray(arr)
        if arr.ndim != 2 or arr.shape[1] != comps:
            fail("section %s has the wrong shape %s" % (name, arr.shape))
        raw = arr.tobytes()
        layout.append({"name": name, "type": kind, "components": comps, "count": int(arr.shape[0]), "offset": len(blob), "bytes": len(raw)})
        blob += raw
    meta = {
        "format": "w3d", "version": 2, "id": ident, "plan": plan,
        "frame": "X forward (head), Y up, Z the animal's right side; X extent 1, lowest point on y = 0",
        "counts": {"vertices": int(len(V)), "triangles": int(len(F)), "bones": len(bones)},
        "indexType": index_type, "binBytes": len(blob), "layout": layout,
        "bbox": {"min": r5(V.min(0)), "max": r5(V.max(0))},
        "bones": [{"name": b["name"], "parent": int(b["parent"]), "side": int(b["side"]), "head": r5(b["head"]), "tail": r5(b["tail"])} for b in bones],
        "legs": [{"name": leg.name, "front": bool(leg.front), "side": int(leg.side), "parent": int(leg.parent), "z": bool(leg.z),
                  "upper": leg.bones[0], "lower": leg.bones[1], "foot": leg.bones[2],
                  "bottom": round(leg.bottom, 5), "top": round(leg.top, 5), "radius": round(leg.r_top, 5), "why": leg.why} for leg in legs],
        "texture": skin["texture"] if skin is not None else None,
        "diagnostics": {"axes": axes, "pieces": pieces, "rawVolume": round(volume, 6), "simplify": method,
                        "headTurn": round(turn, 1), "tailStraightened": round(bend["most"], 4) if bend is not None else 0, "numbers": numbers,
                        "height": round(height, 5), "settings": {k: (list(val) if isinstance(val, tuple) else val) for k, val in sorted(settings.items())}},
    }
    json_path = os.path.join(out_dir, ident + ".w3d.json")
    bin_path = os.path.join(out_dir, ident + ".w3d.bin")
    with open(json_path, "w") as fh:
        json.dump(meta, fh, separators=(",", ":"))
    with open(bin_path, "wb") as fh:
        fh.write(bytes(blob))
    total = os.path.getsize(json_path) + os.path.getsize(bin_path) + (skin["texture"]["bytes"] if skin is not None else 0)
    print("wrote %s (%d bytes) and %s (%d bytes): %.1f KB in all, skin picture included" % (json_path, os.path.getsize(json_path), bin_path, os.path.getsize(bin_path), total / 1024.0))
    for item in layout:
        print("  section %-9s %-7s x%d  count %6d  offset %7d  bytes %7d" % (item["name"], item["type"], item["components"], item["count"], item["offset"], item["bytes"]))
    if total > SIZE_LIMIT:
        warn("bigger than the wanted %d KB" % (SIZE_LIMIT // 1024))

    png_path = os.path.join(out_dir, ident + "-rig-check.png")
    try:
        rig_check(png_path, V, F, C, strongest, bones, legs, "%s (%s): %d corners, %d triangles, %d bones" % (ident, plan, len(V), len(F), len(bones)))
        print("wrote " + png_path)
    except Exception as err:  # noqa: BLE001  (the picture is only a help: never lose the model over it)
        traceback.print_exc(file=sys.stdout)
        warn("the rig-check picture could not be drawn (%s)" % err)

    # ---- last look: a bone that leads almost no corners is worth knowing about, but does not stop anything
    weak = [b["name"] for n, b in enumerate(bones) if per_bone[n] < 5]
    if weak:
        warn("these bones lead almost no corners (look at them in the rig-check picture): " + ", ".join(weak))
    # ---- the numbers to compare from run to run, on one line
    fit = (skin["texture"].get("fit") or {}) if skin is not None else {}
    print("NUMBERS %s: edge-on dots %s, flecks rejected %s (%s dots), legs found %s, head turned %+.0f degrees, tail straightened %s, ears split %s"
          % (ident, ("%.0f%%" % (100.0 * fit["edgeOn"])) if "edgeOn" in fit else "n/a (picture not used)", fit.get("flecks", "n/a"), fit.get("fleckDots", "n/a"),
             ("%d of 4%s" % (numbers.get("legsFound", 0), " (pairs of legs in a row, each rigged as one)" if numbers.get("legsInARow") else "")) if quad else "n/a",
             turn, ("%.3f" % bend["most"]) if bend is not None else "no", "yes" if numbers.get("earsSplit") else "no"))
    print("BUILD3D OK: " + ident, flush=True)


if __name__ == "__main__":
    try:
        main()
    except SystemExit as stop:
        if stop.code not in (0, None):
            print("build3d stopped with exit code %s (the reason is on the BUILD3D ERROR line above)" % stop.code, flush=True)
        raise
    except BaseException as err:  # noqa: BLE001
        traceback.print_exc(file=sys.stdout)
        print("BUILD3D ERROR: stopped by an unexpected %s: %s (details just above)" % (type(err).__name__, err), flush=True)
        print("::error::build3d: unexpected %s: %s" % (type(err).__name__, err), flush=True)
        sys.exit(3)
