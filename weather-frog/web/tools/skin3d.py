"""Makes the skin picture (texture) of a rigged 3D animal. Used by build3d.py; runs in the cloud only.

The lightened mesh is unwrapped into six flat views (seen from the right, left, top, bottom, front and
back: every triangle goes to the view it faces most), laid out side by side in one square picture.
Each dot of that picture belongs to one place on the animal's surface, and gets its colour like this:

  1. If the place can be seen in the source picture (the picture the 3D model was made from), it takes
     the picture's colour there. The camera that took the picture is found by matching the model's
     outline to the animal's outline in the picture.
  2. If not, but the same place on the other side of the body can be seen (an animal is its own mirror
     image left to right), it takes the colour from there.
  3. Otherwise it keeps the colour the 3D model came with (top of the back, belly, hidden parts).
  The three are blended smoothly by how squarely the surface faces the camera.

Coordinates: "standard" is the frame build3d.py works in (X forward, Y up, Z the animal's right, length 1);
"raw" is the frame the model file came in, which is the frame of the camera.
"""
import os

import numpy as np
from PIL import Image
from scipy import ndimage
from scipy.spatial import cKDTree

# ---------------------------------------------------------------- settings (printed by bake)
TEX_SIZE = 1024              # the skin picture is this many dots square
MARGIN = 8                   # empty dots between the six views (filled with the nearest colour afterwards)
CAM_DISTANCES = (1.9, 3.0, 60.0)   # camera distances tried, in raw units (the model maker's own camera sits at 1.9; 60 = no perspective)
CAM_YAWS = tuple(range(-12, 13, 2))  # camera turns about the upright axis that are tried, in degrees
FIT_GRID = 256               # outlines are compared on a grid this size
FIT_GOOD = 0.90              # outline overlap from here up is a good fit
FIT_MIN = 0.75               # below this the source picture is not used at all
FACE_LO = 0.15               # a surface turned this little toward the camera takes nothing from the picture...
FACE_HI = 0.50               # ...and from here on takes it fully (cosine of the angle)
DEPTH_EPS = 0.02             # a place this far (raw units) behind the nearest surface still counts as seen
MIRROR_NEAR = 0.012          # mirrored colour: the mirrored place must be this close to the real surface (standard units)...
MIRROR_FAR = 0.035           # ...fading to nothing at this distance
MASK_SHRINK = 2              # the picture's animal outline is pulled in by this many dots, so no background leaks in
GAIN_LIMITS = (0.6, 1.6)     # the model's own colours are tinted toward the picture's by a factor kept within this
QUALITIES = (90, 84, 78, 70, 60, 50)   # picture file quality settings tried, best first, until the file is small enough

# the six views: (axis the view looks along, +1 = seen from the positive side) in standard axes x=0, y=1, z=2
VIEWS = ((2, 1), (2, -1), (1, 1), (1, -1), (0, 1), (0, -1))
VIEW_NAMES = ("right side", "left side", "top", "bottom", "front", "back")


def smoothstep(a, b, x):
    t = np.clip((x - a) / max(b - a, 1e-9), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# ---------------------------------------------------------------- unwrapping
def unwrap(V, F):
    """Gives every triangle one of the six views and every corner a place in the skin picture.
    A corner used by triangles of different views is doubled, one copy per view.
    Returns (remap, F2, px, view_of_corner): new corner n is old corner remap[n], at dot px[n] = (column, row)."""
    fn = np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]])
    axis = np.abs(fn).argmax(1)
    positive = fn[np.arange(len(F)), axis] > 0
    view = np.where(axis == 2, 0, np.where(axis == 1, 2, 4)) + np.where(positive, 0, 1)
    keys = F.astype(np.int64) * 6 + view[:, None]
    uniq, inv = np.unique(keys.ravel(), return_inverse=True)
    remap, corner_view = (uniq // 6).astype(np.int64), (uniq % 6).astype(np.int64)
    F2 = np.asarray(inv).reshape(-1, 3)

    lo, hi = V.min(0), V.max(0)
    xe, ye, ze = [max(float(hi[k] - lo[k]), 1e-6) for k in range(3)]
    scale = min((TEX_SIZE - 3 * MARGIN) / max(2 * xe, 2 * ze), (TEX_SIZE - 4 * MARGIN) / (2 * ye + ze))
    row_b, row_c = MARGIN + ye * scale + MARGIN, MARGIN + ye * scale + MARGIN + ze * scale + MARGIN
    # for each view: (which standard axis runs across, which runs up, left edge, top edge)
    place = [(0, 1, MARGIN, MARGIN), (0, 1, MARGIN + xe * scale + MARGIN, MARGIN),
             (0, 2, MARGIN, row_b), (0, 2, MARGIN + xe * scale + MARGIN, row_b),
             (2, 1, MARGIN, row_c), (2, 1, MARGIN + ze * scale + MARGIN, row_c)]
    P = V[remap]
    px = np.zeros((len(P), 2))
    for k, (across, upward, left, top) in enumerate(place):
        sel = corner_view == k
        px[sel, 0] = left + (P[sel, across] - lo[across]) * scale
        px[sel, 1] = top + (hi[upward] - P[sel, upward]) * scale
    return remap, F2, px, corner_view, view, scale


def rasterise(xy, depth, width, height):
    """Draws triangles into a grid, nearest first. xy: (T, 3, 2) dot coordinates, depth: (T, 3), smaller = nearer.
    Returns (face, bary): for every dot the triangle seen there (-1 = none) and where in that triangle."""
    face = np.full((height, width), -1, dtype=np.int32)
    bary = np.zeros((height, width, 3), dtype=np.float32)
    zbuf = np.full((height, width), np.inf)
    x0, y0, x1, y1, x2, y2 = xy[:, 0, 0], xy[:, 0, 1], xy[:, 1, 0], xy[:, 1, 1], xy[:, 2, 0], xy[:, 2, 1]
    det = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
    xa = np.clip(np.floor(xy[:, :, 0].min(1) - 0.5).astype(int), 0, width - 1)
    xb = np.clip(np.ceil(xy[:, :, 0].max(1) - 0.5).astype(int), 0, width - 1)
    ya = np.clip(np.floor(xy[:, :, 1].min(1) - 0.5).astype(int), 0, height - 1)
    yb = np.clip(np.ceil(xy[:, :, 1].max(1) - 0.5).astype(int), 0, height - 1)
    edge = -1e-3                                                        # a dot centre just outside an edge still counts (no cracks between triangles)
    for t in range(len(xy)):
        d = det[t]
        if abs(d) < 1e-12:
            continue
        gx, gy = np.meshgrid(np.arange(xa[t], xb[t] + 1) + 0.5, np.arange(ya[t], yb[t] + 1) + 0.5)
        w0 = ((y1[t] - y2[t]) * (gx - x2[t]) + (x2[t] - x1[t]) * (gy - y2[t])) / d
        w1 = ((y2[t] - y0[t]) * (gx - x2[t]) + (x0[t] - x2[t]) * (gy - y2[t])) / d
        w2 = 1.0 - w0 - w1
        z = w0 * depth[t, 0] + w1 * depth[t, 1] + w2 * depth[t, 2]
        rows, cols = slice(ya[t], yb[t] + 1), slice(xa[t], xb[t] + 1)
        better = (w0 >= edge) & (w1 >= edge) & (w2 >= edge) & (z < zbuf[rows, cols])
        if better.any():
            zbuf[rows, cols][better] = z[better]
            face[rows, cols][better] = t
            bary[rows, cols][better] = np.stack([w0[better], w1[better], w2[better]], axis=1)
    return face, bary


# ---------------------------------------------------------------- the camera of the source picture
class Camera:
    """side: +1 = the camera sits on the raw +X side, -1 = on the -X side. yaw: degrees about raw Z.
    dist: distance from the model's middle (raw units). zoom, cx, cy: picture dots per unit of view, and the picture's centre."""

    def __init__(self, side, yaw, dist, middle):
        a = np.radians(yaw)
        self.side, self.yaw, self.dist, self.middle = side, yaw, dist, np.asarray(middle, dtype=float)
        self.toward = side * np.array([np.cos(a), np.sin(a), 0.0])     # from the model toward the camera
        self.right = side * np.array([-np.sin(a), np.cos(a), 0.0])     # the picture's right
        self.up = np.array([0.0, 0.0, 1.0])                             # the picture's up
        self.zoom, self.cx, self.cy = 1.0, 0.0, 0.0

    def view(self, raw):
        p = raw - self.middle
        depth = self.dist - p @ self.toward
        return (p @ self.right) / depth, (p @ self.up) / depth, depth

    def dots(self, raw):
        x, y, depth = self.view(raw)
        return self.cx + self.zoom * x, self.cy - self.zoom * y, depth


def outline(u, v, size):
    """The filled outline of a cloud of dots on a size x size grid."""
    iu, iv = np.round(u).astype(int), np.round(v).astype(int)
    ok = (iu >= 0) & (iu < size) & (iv >= 0) & (iv < size)
    g = np.zeros((size, size), dtype=bool)
    g[iv[ok], iu[ok]] = True
    return ndimage.binary_fill_holes(ndimage.binary_closing(g, structure=np.ones((3, 3), dtype=bool), iterations=2))


def overlap(a, b):
    both, either = int((a & b).sum()), int((a | b).sum())
    return both / float(max(either, 1))


def fit_camera(raw_pts, mask, log):
    """Finds the camera whose view of the model best covers the animal in the picture. Returns (camera, overlap);
    the camera's dots are in the picture's own size."""
    size = FIT_GRID
    small = np.asarray(Image.fromarray((mask * 255).astype(np.uint8)).resize((size, size), Image.BILINEAR)) > 127
    rows, cols = np.nonzero(small)
    if len(rows) < 50:
        return None, 0.0
    m_x0, m_x1, m_y0, m_y1 = cols.min(), cols.max() + 1, rows.min(), rows.max() + 1
    pts = raw_pts[:: max(1, len(raw_pts) // 80000)]
    middle = (pts.min(0) + pts.max(0)) / 2.0
    best, table = None, []
    for side in (1, -1):
        for dist in CAM_DISTANCES:
            for yaw in CAM_YAWS:
                cam = Camera(side, yaw, dist, middle)
                x, y, depth = cam.view(pts)
                if depth.min() <= 0.05:
                    continue
                w, h = max(float(np.ptp(x)), 1e-9), max(float(np.ptp(y)), 1e-9)
                cam.zoom = 0.5 * ((m_x1 - m_x0) / w + (m_y1 - m_y0) / h)
                cam.cx = (m_x0 + m_x1) / 2.0 - cam.zoom * (x.min() + x.max()) / 2.0
                cam.cy = (m_y0 + m_y1) / 2.0 + cam.zoom * (y.min() + y.max()) / 2.0
                score = overlap(outline(cam.cx + cam.zoom * x, cam.cy - cam.zoom * y, size), small)
                table.append((score, side, dist, yaw))
                if best is None or score > best[0]:
                    best = (score, cam)
    if best is None:
        return None, 0.0
    table.sort(reverse=True)
    log("  camera fit, best five (overlap, side, distance, yaw): " + "; ".join("%.3f %+d %.1f %+d" % row for row in table[:5]))
    for side in (1, -1):
        log("  camera fit: best overlap with the camera on the raw %sX side: %.3f"
            % ("+" if side > 0 else "-", max([row[0] for row in table if row[1] == side] or [0.0])))
    score, cam = best
    x, y, _ = cam.view(pts)
    for _ in range(2):                                                  # small nudges of size and place
        improved = False
        for dz in (0.96, 0.98, 1.0, 1.02, 1.04):
            for dx in (-4, -2, 0, 2, 4):
                for dy in (-4, -2, 0, 2, 4):
                    zoom, cx, cy = cam.zoom * dz, cam.cx + dx, cam.cy + dy
                    s = overlap(outline(cx + zoom * x, cy - zoom * y, size), small)
                    if s > score + 1e-6:
                        score, keep, improved = s, (zoom, cx, cy), True
        if not improved:
            break
        cam.zoom, cam.cx, cam.cy = keep
    k = mask.shape[0] / float(size)
    cam.zoom, cam.cx, cam.cy = cam.zoom * k, cam.cx * k, cam.cy * k
    return cam, score


def depth_map(cam, raw_pts, size):
    """For every dot of the picture: how far the nearest part of the model is (infinite where there is none)."""
    u, v, depth = cam.dots(raw_pts)
    iu, iv = np.round(u).astype(int), np.round(v).astype(int)
    ok = (iu >= 0) & (iu < size) & (iv >= 0) & (iv < size)
    z = np.full((size, size), np.inf)
    np.minimum.at(z, (iv[ok], iu[ok]), depth[ok])
    return ndimage.minimum_filter(z, size=3)                            # closes pin holes between the measuring points


class Picture:
    """Looks colours up in the source picture for places on the model."""

    def __init__(self, rgb, mask, cam, zmap):
        self.rgb, self.cam, self.zmap, self.size = rgb.astype(np.float32), cam, zmap, rgb.shape[0]
        inner = ndimage.binary_erosion(mask, structure=np.ones((3, 3), dtype=bool), iterations=MASK_SHRINK)
        self.inner = inner.astype(np.float32)

    def look(self, raw, raw_normal):
        """Returns (colours, weight 0..1) for raw places with their outward directions."""
        u, v, depth = self.cam.dots(raw)
        to_cam = self.cam.middle + self.cam.toward * self.cam.dist - raw
        to_cam /= np.maximum(np.linalg.norm(to_cam, axis=1, keepdims=True), 1e-9)
        facing = (raw_normal * to_cam).sum(1)
        coords = np.stack([v, u])
        inside = (u >= 0) & (u <= self.size - 1) & (v >= 0) & (v <= self.size - 1)
        iu, iv = np.clip(np.round(u).astype(int), 0, self.size - 1), np.clip(np.round(v).astype(int), 0, self.size - 1)
        seen = inside & (depth <= self.zmap[iv, iu] + DEPTH_EPS)
        on_animal = ndimage.map_coordinates(self.inner, coords, order=1, mode="nearest") > 0.95
        col = np.stack([ndimage.map_coordinates(self.rgb[:, :, k], coords, order=1, mode="nearest") for k in range(3)], axis=1)
        weight = smoothstep(FACE_LO, FACE_HI, facing) * seen * on_animal
        return col, weight


# ---------------------------------------------------------------- the whole job
def bake(V, F, N, full_v, full_c, dense, to_raw, rot, mirror_z, picture_path, mask_path, out_dir, ident, budget, log, warn):
    """Unwraps the lightened mesh (V, F, N: standard frame) and paints its skin picture.

    full_v, full_c: corners and colours of the model before lightening (standard frame); dense: measuring
    points on its surface; to_raw(points): standard -> raw; rot: the turn from raw to standard (rows);
    mirror_z: where the animal's mid-plane is (standard z); budget: the most bytes the picture file may take.
    Returns {"remap", "faces", "uv", "texture": {...}}; raises if the picture cannot be made.
    """
    log("skin: picture %d x %d, settings FACE %.2f..%.2f, DEPTH_EPS %.3f, MIRROR %.3f..%.3f, FIT_MIN %.2f"
        % (TEX_SIZE, TEX_SIZE, FACE_LO, FACE_HI, DEPTH_EPS, MIRROR_NEAR, MIRROR_FAR, FIT_MIN))
    remap, F2, px, corner_view, tri_view, scale = unwrap(V, F)
    counts = np.bincount(tri_view, minlength=6)
    log("skin: unwrapped at %.0f dots per body length; corners %d -> %d; triangles per view: %s"
        % (scale, len(V), len(remap), ", ".join("%s %d" % (VIEW_NAMES[k], counts[k]) for k in range(6))))
    V2, N2 = V[remap], N[remap]
    # nearer to the viewer of each view = further along that view's axis
    depth = np.zeros(len(V2))
    for k, (axis, sign) in enumerate(VIEWS):
        sel = corner_view == k
        depth[sel] = -sign * V2[sel, axis]
    face, bary = rasterise(px[F2], depth[F2], TEX_SIZE, TEX_SIZE)
    filled = face >= 0
    if int(filled.sum()) < 1000:
        raise RuntimeError("the unwrapped mesh covers almost none of the skin picture")
    tri = F2[face[filled]]
    w = bary[filled].astype(np.float64)
    w /= np.maximum(w.sum(1, keepdims=True), 1e-9)
    P = (V2[tri] * w[:, :, None]).sum(1)                                # the place on the animal of every painted dot
    Nn = (N2[tri] * w[:, :, None]).sum(1)
    Nn /= np.maximum(np.linalg.norm(Nn, axis=1, keepdims=True), 1e-9)
    log("skin: %d dots to paint (%.0f%% of the picture)" % (len(P), 100.0 * filled.mean()))

    # 3. the model's own colours
    tree = cKDTree(full_v)
    _, near = tree.query(P)
    own = full_c[near].astype(np.float64)
    colour, source = own.copy(), "the model's own colours only"
    fit = {"used": False}

    pic = None
    if picture_path and os.path.exists(picture_path):
        rgb = np.asarray(Image.open(picture_path).convert("RGB"))
        if rgb.shape[0] != rgb.shape[1]:
            raise RuntimeError("the source picture must be square, not %s" % (rgb.shape,))
        if mask_path and os.path.exists(mask_path):
            mask = np.asarray(Image.open(mask_path).convert("L").resize((rgb.shape[1], rgb.shape[0]), Image.BILINEAR)) > 127
            log("skin: source picture %s (%d x %d), animal outline from %s" % (picture_path, rgb.shape[1], rgb.shape[0], mask_path))
        else:
            corner = np.median(np.stack([rgb[:4, :4].reshape(-1, 3), rgb[:4, -4:].reshape(-1, 3), rgb[-4:, :4].reshape(-1, 3), rgb[-4:, -4:].reshape(-1, 3)]).reshape(-1, 3), axis=0)
            mask = np.abs(rgb.astype(int) - corner.astype(int)).max(2) > 24
            log("skin: source picture %s; no outline file, so everything unlike the corner colour %s counts as animal" % (picture_path, corner.astype(int).tolist()))
        raw_dense = to_raw(dense)
        cam, score = fit_camera(raw_dense, mask, log)
        fit = {"used": False, "overlap": round(float(score), 4)}
        if cam is None:
            warn("the animal could not be found in the source picture: the skin keeps the model's own colours")
        else:
            log("skin: camera on the raw %sX side, turned %+d degrees, distance %.1f; outline overlap %.3f (1 = perfect)"
                % ("+" if cam.side > 0 else "-", cam.yaw, cam.dist, score))
            fit.update({"side": int(cam.side), "yaw": int(cam.yaw), "distance": float(cam.dist)})
            if score < FIT_MIN:
                warn("the model's outline covers only %.2f of the animal in the source picture (under %.2f): the picture is NOT used, "
                     "the skin keeps the model's own colours" % (score, FIT_MIN))
            else:
                if score < FIT_GOOD:
                    warn("the model's outline covers %.2f of the animal in the source picture (under %.2f): expect colours slightly out of place" % (score, FIT_GOOD))
                pic = Picture(rgb, mask, cam, depth_map(cam, raw_dense, rgb.shape[0]))
                try:
                    check = np.zeros(rgb.shape, dtype=np.uint8)
                    u, v, _ = cam.dots(raw_dense[:: max(1, len(raw_dense) // 200000)])
                    model = outline(u, v, rgb.shape[0])
                    check[..., 0] = np.where(mask, 255, 0)              # red: the animal in the picture
                    check[..., 1] = np.where(model, 255, 0)             # green: the model seen by the fitted camera (yellow = both)
                    Image.fromarray(np.concatenate([rgb, check], axis=1)).save(os.path.join(out_dir, ident + "-skin-fit.png"))
                except Exception as err:  # noqa: BLE001  (only a help picture)
                    warn("the camera-fit help picture could not be saved (%s)" % err)
    else:
        log("skin: no source picture was given: the skin keeps the model's own colours")

    if pic is not None:
        # 1. straight from the picture
        raw_n = Nn @ rot
        direct, w_direct = pic.look(to_raw(P), raw_n)
        # 2. from the same place on the other side of the body, if that place really is on the animal
        Pm, Nm = P.copy(), Nn.copy()
        Pm[:, 2] = 2.0 * mirror_z - Pm[:, 2]
        Nm[:, 2] = -Nm[:, 2]
        off, _ = tree.query(Pm)
        mirrored, w_mirror = pic.look(to_raw(Pm), Nm @ rot)
        w_mirror = w_mirror * (1.0 - smoothstep(MIRROR_NEAR, MIRROR_FAR, off))
        # tint the model's own colours toward the picture's, so the joins do not show
        sure = w_direct > 0.6
        if int(sure.sum()) > 500:
            gain = np.clip(direct[sure].mean(0) / np.maximum(own[sure].mean(0), 1.0), GAIN_LIMITS[0], GAIN_LIMITS[1])
            own = np.clip(own * gain, 0, 255)
            log("skin: the model's own colours are tinted by %s to match the picture" % np.round(gain, 2).tolist())
        rest = w_mirror[:, None] * mirrored + (1.0 - w_mirror[:, None]) * own
        colour = w_direct[:, None] * direct + (1.0 - w_direct[:, None]) * rest
        share_direct = float(w_direct.mean())
        share_mirror = float(((1.0 - w_direct) * w_mirror).mean())
        log("skin: colour comes %.0f%% from the picture, %.0f%% from the picture mirrored, %.0f%% from the model's own colours"
            % (share_direct * 100, share_mirror * 100, (1.0 - share_direct - share_mirror) * 100))
        source = "the source picture, its mirror image and the model's own colours"
        fit.update({"used": True, "fromPicture": round(share_direct, 3), "fromMirror": round(share_mirror, 3)})

    image = np.zeros((TEX_SIZE, TEX_SIZE, 3), dtype=np.uint8)
    image[filled] = np.clip(np.round(colour), 0, 255).astype(np.uint8)
    # dots that belong to no triangle take the nearest painted colour, so nothing dark bleeds in at the edges
    idx = ndimage.distance_transform_edt(~filled, return_distances=False, return_indices=True)
    image = image[idx[0], idx[1]]

    name, size = None, 0
    for kind, ext in (("WEBP", ".w3d.webp"), ("JPEG", ".w3d.jpg")):
        try:
            for quality in QUALITIES:
                path = os.path.join(out_dir, ident + ext)
                Image.fromarray(image).save(path, kind, quality=quality)
                size = os.path.getsize(path)
                if size <= budget:
                    break
            name = ident + ext
            log("skin: wrote %s (%s, quality %d, %d bytes; room was %d bytes)" % (path, kind, quality, size, budget))
            if size > budget:
                warn("the skin picture is bigger than its share of the size limit even at the lowest quality")
            break
        except Exception as err:  # noqa: BLE001
            warn("the skin picture could not be saved as %s (%s)" % (kind, err))
    if name is None:
        raise RuntimeError("the skin picture could not be saved in any format")
    uv = px / float(TEX_SIZE)
    return {"remap": remap, "faces": F2, "uv": uv,
            "texture": {"file": name, "width": TEX_SIZE, "height": TEX_SIZE, "bytes": int(size), "source": source, "fit": fit}}
