"""Turns a raw animal model into a small rigged model the app can animate.

Usage: python build3d.py <mesh.glb> <id> <plan> <out_dir>      (plan: walker, hopper, frog or bat)

Steps: keep the largest connected piece, work out which way is up / forward and turn the
model into the standard frame, make it lighter (about 12k triangles), fit a skeleton,
give every corner its bone weights, and write three files into <out_dir>:

  <id>.w3d.json       bones, counts, bounding box, what was detected
  <id>.w3d.bin        the mesh itself (layout below)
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
                  hind legs LL, LR (thigh, shin, foot: 9..14). Joints are placed by fixed shares
                  of the model's box (FROG_BODY, FROG_LIMB below), not found on the mesh.
  bat:            0 body (root), 1 head, wings WL, WR (arm, fore, hand: 2..7), legs LL, LR (8, 9).
                  The body width and wing tips are measured; joints sit at fixed shares of the span.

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

# ---------------------------------------------------------------- settings (all printed at the start)
TARGET_TRIANGLES = 12000     # size of the lightened mesh
WELD_TOL = 1e-6              # corners closer than this share of the model size count as one
HEAD_PRIOR = (1, 1)          # the raw models were seen with the head toward +Y: (axis number, sign)
FROG_UP_AXIS = 2             # ...and from above or below along Z (used for the frog, whose feet cannot be counted)
LENGTH_RATIO_TRUST = 1.2     # the measured long axis only overrules HEAD_PRIOR when this much longer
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
LEG_SIGMA_FRAC = 0.07        # softness of the blend between leg bones (share of hip height)
TOP_BLEND = 0.15             # the leg starts to hand over to the body this share below its top
RADIUS_PAD = 1.15            # corners within this many leg radii of the hip line follow the leg
RADIUS_FADE = 1.9            # ...fading to nothing at this many radii
SIDE_RAMP = 0.5              # a leg's pull on the body fades to nothing at the midline, over this share of the hip's distance from it
SMOOTH_ROUNDS = 3            # rounds of weight smoothing over mesh neighbours
SMOOTH_MIX = 0.5             # how much each round moves a corner toward its neighbours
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
SIZE_LIMIT = 400 * 1024      # wanted size of json + bin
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
    scores, best = {}, None
    for axis in range(3):
        for sign in (1, -1):
            s = end_score(points, axis, sign)
            key = axis_name(axis, sign)
            scores[key] = s
            print("  feet test, end toward %s: %d blobs, fill %.3f, score %.3f" % (key, s["blobs"], s["fill"], s["score"]))
            if best is None or s["score"] > best[2]:
                best = (axis, sign, s["score"], key)
    down_axis, down_sign, down_score, down_key = best
    if down_score < 0.3:
        warn("no end looks clearly like four feet (best score %.3f): the 'down' choice may be wrong" % down_score)
    if scores[down_key]["blobs"] != 4:
        warn("the feet end shows %d blobs, not 4" % scores[down_key]["blobs"])
    forced_up = override("W3D_UP")
    if forced_up:
        down_axis, down_sign = forced_up[0], -forced_up[1]
        down_key = axis_name(down_axis, down_sign)
    rest = [a for a in range(3) if a != down_axis]
    long_axis = rest[0] if ext[rest[0]] >= ext[rest[1]] else rest[1]
    prior_axis, prior_sign = HEAD_PRIOR
    if prior_axis in rest and prior_axis != long_axis:
        other = long_axis
        if ext[prior_axis] * LENGTH_RATIO_TRUST >= ext[other]:
            long_axis = prior_axis
        else:
            warn("the model is much longer along %s than along %s, so %s is taken as the body length (not as told)"
                 % (AXES[other], AXES[prior_axis], AXES[other]))
    det_sign, conf, ends = head_end_scores(points, v, c, down_axis, down_sign, long_axis)
    det_key = axis_name(long_axis, det_sign)
    if long_axis == prior_axis:
        head_sign, source = prior_sign, "as told"
        if det_sign != prior_sign:
            warn("the head test prefers %s (by %.3f), but the model was described with the head toward %s: keeping the description"
                 % (det_key, conf, axis_name(prior_axis, prior_sign)))
    else:
        head_sign, source = det_sign, "from the head test"
    forced_head = override("W3D_HEAD")
    if forced_head:
        long_axis, head_sign, source = forced_head[0], forced_head[1], "W3D_HEAD"
    rot, side_key = make_rot(long_axis, head_sign, down_axis, -down_sign)
    up_key, head_key = axis_name(down_axis, -down_sign), axis_name(long_axis, head_sign)
    print("DETECTED  up (the back) = raw %s, feet toward raw %s (score %.3f)" % (up_key, down_key, down_score))
    print("DETECTED  head = raw %s (%s; the head test says %s, by %.3f)" % (head_key, source, det_key, conf))
    print("DETECTED  the animal's right side = raw %s (follows from the two above, nothing is mirrored)" % side_key)
    diag = {"rawExtent": r5(ext), "feetScores": scores, "up": up_key, "feet": down_key, "head": head_key,
            "headSource": source, "headShapeTest": det_key, "headShapeConfidence": round(conf, 3), "headEnds": ends, "right": side_key}
    return rot, diag


def plan_axes(points, plan):
    """Frog and bat: their feet cannot be counted, so the axes come from the overall shape and from how
    the raw models were described (head toward +Y, seen from above or below along Z)."""
    ext = np.ptp(points, axis=0)
    print("raw size along X, Y, Z: %s" % np.round(ext, 4).tolist())
    prior_axis, prior_sign = HEAD_PRIOR
    clue = {}
    if plan == "bat":
        up_axis, lat_axis = int(ext.argmin()), int(ext.argmax())     # wings spread flat: thinnest = up/down, widest = wing tip to wing tip
        if up_axis == lat_axis:
            fail("the bat model has no clear flat direction")
        fwd_axis = 3 - up_axis - lat_axis
        lat = points[:, lat_axis]
        mid, half = (lat.min() + lat.max()) / 2.0, max(np.ptp(lat) / 2.0, 1e-9)
        centre, far = np.abs(lat - mid) < 0.12 * half, np.abs(lat - mid) > 0.5 * half
        offset = float(np.median(points[centre, up_axis]) - np.median(points[far, up_axis])) if centre.any() and far.any() else 0.0
        up_sign = -1 if offset > 0 else 1                             # the body hangs below the wing sheet
        clue = {"bodyBelowWings": round(offset / max(float(ext[up_axis]), 1e-9), 3)}
        print("  bat up test: the body's middle lies %.4f toward +%s of the wing sheet (%.2f of the thickness), so the belly is taken to be that way"
              % (offset, AXES[up_axis], clue["bodyBelowWings"]))
        if abs(clue["bodyBelowWings"]) < 0.05:
            warn("the bat's body is hardly offset from its wings: up/down is a guess (set W3D_UP to overrule)")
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
    for front in (True, False):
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
                region = (lab == lab[j]) & (owner == i)       # this leg's share of the piece it stands in
                if not region.any():
                    if leg.started:
                        stop(leg, k, "nothing found above it")
                    continue
                xs, zs = GX[region], GZ[region]
                width_x, width_z = float(xs.max() - xs.min()) + cell, float(zs.max() - zs.min()) + cell
                area = np.pi / 4.0 * width_x * width_z
                cx, cz = float(xs.mean()), float(zs.mean())
                forced = i in force and k * dy < force[i] - 1e-9
                if len(leg.levels) >= MIN_LEVELS:
                    usual = float(np.median([lv["area"] for lv in leg.levels]))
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
            force[short] = legs[tall].top
            print("  leg %s stopped at y = %.3f, its partner %s at y = %.3f: following %s again up to the partner's height"
                  % (legs[short].name, legs[short].top, legs[tall].name, legs[tall].top, legs[short].name))
    if force:
        legs = track(force)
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
    bw = float(edges[thin[0]]) if len(thin) else 0.15 * half
    bw = float(np.clip(bw, BAT_BODY_MIN * half, BAT_BODY_MAX * half))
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
    feet = []
    for s, tag in ((-1, "L"), (1, "R")):
        zs = P[:, 2] * s
        tip = float(np.percentile(zs, 99.8))
        span = tip - bw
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
    return bones, {"bw": bw, "half": half}


def bat_weights(V, bones, info):
    bw = info["bw"]
    n = len(V)
    d2 = np.stack([seg_dist2(V, b["head"], b["tail"]) for b in bones], axis=1)
    wing = smoothstep(BAT_WING_IN * bw, BAT_WING_OUT * bw, np.abs(V[:, 2]))
    W = np.zeros((n, len(bones)))
    leg_total = np.zeros(n)
    for idx in (8, 9):
        b = bones[idx]
        on = V[:, 2] * b["side"] > 0
        near = 1.0 - smoothstep(0.4 * bw, 1.0 * bw, np.sqrt(d2[:, idx]))
        behind = 1.0 - smoothstep(b["head"][0] - 0.04, b["head"][0] + 0.04, V[:, 0])
        W[:, idx] = near * behind * on * (1.0 - wing)
        leg_total += W[:, idx]
    for base in (2, 5):
        cols = [base, base + 1, base + 2]
        on = V[:, 2] * bones[base]["side"] > 0
        span = float(np.linalg.norm(bones[base + 2]["tail"] - bones[base]["head"]))
        W[np.ix_(on, cols)] = soft_share(d2[np.ix_(on, cols)], BAT_WING_SIGMA * span) * wing[on, None]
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
    for i, leg in enumerate(legs):
        sigma = LEG_SIGMA_FRAC * (leg.hip[1] - leg.bottom)
        W[:, leg.bones] = soft_share(d2[:, leg.bones], sigma) * share[:, [i]]
    return W, forbid, member


def side_forbid(V, bones):
    """Frog and bat: a limb of one side never moves corners on the other side."""
    forbid = np.zeros((len(V), len(bones)), dtype=bool)
    for n, b in enumerate(bones):
        if b["side"]:
            forbid[V[:, 2] * b["side"] < 0, n] = True
    return forbid


def finish_weights(W, F, forbid):
    """Smooths the weights over mesh neighbours and packs the four strongest bones of every corner into bytes."""
    n = len(W)
    ei = F[:, [0, 1, 2, 1, 2, 0]].ravel()
    ej = F[:, [1, 2, 0, 0, 1, 2]].ravel()
    A = coo_matrix((np.ones(len(ei)), (ei, ej)), shape=(n, n)).tocsr()
    A.data[:] = 1.0
    deg = np.maximum(np.asarray(A.sum(1)).ravel(), 1.0)
    for _ in range(SMOOTH_ROUNDS):
        W = (1.0 - SMOOTH_MIX) * W + SMOOTH_MIX * np.asarray(A @ W) / deg[:, None]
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
    if len(sys.argv) != 5:
        fail("usage: python build3d.py <mesh.glb> <id> <plan> <out_dir>")
    src, ident, plan, out_dir = sys.argv[1:5]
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
    rot, axes = detect_axes(pts, v, c) if quad else plan_axes(pts, plan)
    v, pts = v @ rot.T, pts @ rot.T
    lo, hi = v.min(0), v.max(0)
    length = float(hi[0] - lo[0])
    shift = np.array([(lo[0] + hi[0]) / 2, lo[1], (lo[2] + hi[2]) / 2])
    v, pts = (v - shift) / length, (pts - shift) / length
    height = float(v[:, 1].max())
    print("standard frame: length 1.000, height %.3f, width %.3f" % (height, np.ptp(v[:, 2])))

    legs, grid, zc, info = [], None, 0.0, None
    if quad:
        legs, grid, height = find_legs(pts)
        bones, zc = fit_quad_skeleton(pts, legs, plan)
    elif plan == "frog":
        bones, info = frog_skeleton(pts)
    else:
        bones, info = bat_skeleton(pts)
    print_bones(bones)

    V, F, C, method = simplify(v, f, c, TARGET_TRIANGLES)
    if len(F) < 500:
        fail("lightening left only %d triangles" % len(F))
    F, _ = face_outward(V, F)
    N = corner_normals(V, F)
    print("lightened mesh: %d corners, %d triangles (%s)" % (len(V), len(F), method))

    if quad:
        W, forbid, member = quad_weights(V, bones, legs, grid, zc)
        print("corners inside each leg: " + ", ".join("%s %d" % (leg.name, int((member == i).sum())) for i, leg in enumerate(legs)))
    else:
        W = frog_weights(V, bones, info) if plan == "frog" else bat_weights(V, bones, info)
        forbid = side_forbid(V, bones)
    joints, weights = finish_weights(W, F, forbid)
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
        "format": "w3d", "version": 1, "id": ident, "plan": plan,
        "frame": "X forward (head), Y up, Z the animal's right side; X extent 1, lowest point on y = 0",
        "counts": {"vertices": int(len(V)), "triangles": int(len(F)), "bones": len(bones)},
        "indexType": index_type, "binBytes": len(blob), "layout": layout,
        "bbox": {"min": r5(V.min(0)), "max": r5(V.max(0))},
        "bones": [{"name": b["name"], "parent": int(b["parent"]), "side": int(b["side"]), "head": r5(b["head"]), "tail": r5(b["tail"])} for b in bones],
        "legs": [{"name": leg.name, "front": bool(leg.front), "side": int(leg.side), "parent": int(leg.parent), "z": bool(leg.z),
                  "upper": leg.bones[0], "lower": leg.bones[1], "foot": leg.bones[2],
                  "bottom": round(leg.bottom, 5), "top": round(leg.top, 5), "radius": round(leg.r_top, 5), "why": leg.why} for leg in legs],
        "diagnostics": {"axes": axes, "pieces": pieces, "rawVolume": round(volume, 6), "simplify": method,
                        "height": round(height, 5), "settings": {k: (list(val) if isinstance(val, tuple) else val) for k, val in sorted(settings.items())}},
    }
    json_path = os.path.join(out_dir, ident + ".w3d.json")
    bin_path = os.path.join(out_dir, ident + ".w3d.bin")
    with open(json_path, "w") as fh:
        json.dump(meta, fh, separators=(",", ":"))
    with open(bin_path, "wb") as fh:
        fh.write(bytes(blob))
    total = os.path.getsize(json_path) + os.path.getsize(bin_path)
    print("wrote %s (%d bytes) and %s (%d bytes): %.1f KB in all" % (json_path, os.path.getsize(json_path), bin_path, os.path.getsize(bin_path), total / 1024.0))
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
