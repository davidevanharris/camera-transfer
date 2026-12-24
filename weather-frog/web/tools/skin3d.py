"""Makes the skin picture (texture) of a rigged 3D animal. Used by build3d.py; runs in the cloud only.

The lightened mesh is unwrapped into six flat views (seen from the right, left, top, bottom, front and
back: every triangle goes to the view it faces most), laid out side by side in one square picture.
Each dot of that picture belongs to one place on the animal's surface, and gets its colour like this:

  1. If the place can be seen in the source picture (the picture the 3D model was made from), it takes
     the picture's colour there. The camera that took the picture is found by matching the model's
     outline to the animal's outline in the picture.
  2. If not, it takes the picture's colour "straight through" the animal: a place on the far side is first
     mirrored to the near side (an animal is its own mirror image left to right) and looked up there; the top
     of the back, the belly and the face seen from the front take the colour of the nearest bit of animal in
     the picture. This is only trusted where the picture shows the same part of the body there (trunk for
     trunk, a leg for the same leg or its twin), so a leg never takes the colour of the belly behind it.
     A surface that the camera sees nearly edge-on (the top of the back, the forehead, the chest, the inner
     faces of the limbs: more than about 70 degrees away from the camera's line of sight) takes NOTHING from
     the picture this way, because a sliver of the picture would be stretched into streaks across it.
     Lookups within a few picture dots of a border between a limb and the body are not trusted either, and
     small specks whose colour does not fit their surroundings ("flecks") are thrown out.
  3. If not, it takes a smooth blend of the nearest well-painted skin of the same part of the body (trunk and
     head for themselves, a leg for itself or its twin), measured over the animal in 3D with the left and
     right sides folded onto each other, so the markings run on over the back and the face is its own mirror.
  4. Only then does it keep the colour the 3D model came with.
  The steps are blended smoothly into each other, and the log says how much each one painted in each view.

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
FACE_LO = 0.26               # a surface turned this little toward (or straight away from) the camera takes nothing from the picture (about 75 degrees off)...
FACE_HI = 0.45               # ...and from here on takes it fully (cosine of the angle: about 63 degrees off); in between it fades
PART_ERODE = 3               # picture dots this close to a border between a limb and the body (or another limb) are not trusted
FLECK_TOL = 60               # a mirrored dot this far (0..255) from the middle colour of the painted skin around it is odd...
FLECK_MAX = 24               # ...and odd dots in a speck of at most this many skin-picture dots are thrown out as a fleck
FLECK_AREA = 128             # the surroundings a dot is compared with: about this many skin-picture dots
DEPTH_EPS = 0.02             # a place this far (raw units) behind the nearest surface still counts as seen
MASK_SHRINK = 3              # the picture's animal outline is pulled in by this many dots, so no background leaks in
SNAP_REACH = 14              # a lookup that lands this many picture dots outside the animal still takes the nearest animal colour (fading out)
BLEND_SOFT = 3.0             # joins between the sources are faded over about this many skin-picture dots
FILL_MIN = 40                # a part of the body needs this many picture-painted dots before it can lend its colour to its unpainted ones
FILL_NEIGHBOURS = 24         # ...and each unpainted dot blends this many nearest painted dots of its part (nearer ones count more)
FILL_NEAR = 0.004            # ...where dots nearer than this (body lengths) count about equally
FILL_DETAIL = (0.85, 1.18)   # the model's own light-and-dark pattern is kept on filled dots, within these factors
FLOOD_MIN, FLOOD_MAX = 12, 24  # plain background: a dot this close (0..255) to the border colour counts as background (set from the border's own noise)
SHADOW_BAND = 0.10           # a ground shadow is looked for in this lowest share of the animal's height...
SHADOW_WIDE = 0.15           # ...as a grey strip at least this wide (share of the animal's width)...
SHADOW_THIN = 10             # ...and at most this many dots thick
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

    def __init__(self, rgb, mask, cam, zmap, bones=None, edge=None):
        self.rgb, self.cam, self.zmap, self.size = rgb.astype(np.float32), cam, zmap, rgb.shape[0]
        inner = ndimage.binary_erosion(mask, structure=np.ones((3, 3), dtype=bool), iterations=MASK_SHRINK)
        if not inner.any():
            inner = mask.copy()
        self.inner = inner.astype(np.float32)
        # for every dot of the picture: how far the nearest dot well inside the animal is, and which dot that is
        self.away, self.nearest = ndimage.distance_transform_edt(~inner, return_indices=True)
        self.bones = bones if bones is not None else np.zeros(inner.shape, dtype=np.int64)   # the bone seen at each dot
        # for every dot of the picture: 0 next to a border between two parts of the body, 1 well away from one
        self.edge = edge if edge is not None else np.ones(inner.shape, dtype=np.float32)

    def through(self, raw):
        """The picture's colour where raw places fall in it, hidden or not; a place that falls just outside the
        animal takes the nearest animal colour. Returns (colours, how many dots outside it fell, bone seen there,
        trust 0..1 that the place is not on a border between two parts of the body)."""
        u, v, _ = self.cam.dots(raw)
        u, v = np.nan_to_num(u, nan=-1e6, posinf=1e6, neginf=-1e6), np.nan_to_num(v, nan=-1e6, posinf=1e6, neginf=-1e6)
        cu, cv = np.clip(u, 0, self.size - 1), np.clip(v, 0, self.size - 1)
        iu, iv = np.round(cu).astype(int), np.round(cv).astype(int)
        outside = self.away[iv, iu] + np.hypot(u - cu, v - cv)
        row, col = self.nearest[0][iv, iu], self.nearest[1][iv, iu]
        coords = np.stack([cv, cu])
        smooth = np.stack([ndimage.map_coordinates(self.rgb[:, :, k], coords, order=1, mode="nearest") for k in range(3)], axis=1)
        well_in = ndimage.map_coordinates(self.inner, coords, order=1, mode="nearest") > 0.95
        colours = np.where((well_in & (outside < 0.5))[:, None], smooth, self.rgb[row, col])
        return colours, outside, self.bones[row, col], self.edge[row, col]

    def look(self, raw, raw_normal):
        """Returns (colours, weight 0..1) for raw places with their outward directions."""
        u, v, depth = self.cam.dots(raw)
        to_cam = self.cam.middle + self.cam.toward * self.cam.dist - raw
        to_cam /= np.maximum(np.linalg.norm(to_cam, axis=1, keepdims=True), 1e-9)
        facing = (raw_normal * to_cam).sum(1)
        coords = np.stack([v, u])
        inside = (u >= 0) & (u <= self.size - 1) & (v >= 0) & (v <= self.size - 1)
        iu, iv = np.clip(np.round(u).astype(int), 0, self.size - 1), np.clip(np.round(v).astype(int), 0, self.size - 1)
        seen = inside * (1.0 - smoothstep(DEPTH_EPS, 2.5 * DEPTH_EPS, depth - self.zmap[iv, iu]))
        on_animal = ndimage.map_coordinates(self.inner, coords, order=1, mode="nearest") > 0.95
        col = np.stack([ndimage.map_coordinates(self.rgb[:, :, k], coords, order=1, mode="nearest") for k in range(3)], axis=1)
        weight = smoothstep(FACE_LO, FACE_HI, facing) * seen * on_animal * self.edge[iv, iu]
        return col, weight


# ---------------------------------------------------------------- the animal's outline in a picture with a plain background
def biggest_piece(grid):
    lab, n = ndimage.label(grid)
    if n <= 1:
        return grid
    sizes = np.bincount(lab.ravel())
    sizes[0] = 0
    return lab == int(sizes.argmax())


def animal_outline(rgb, log, warn):
    """Finds the animal in a picture whose background is one plain colour. The background is flooded in from
    the picture's borders (so a grey animal on grey keeps its inside), holes are filled, the largest piece
    is kept, and a thin flat ground shadow under the feet is dropped. Returns a yes/no grid."""
    f = rgb.astype(np.float64)
    ring = np.ones(rgb.shape[:2], dtype=bool)
    ring[4:-4, 4:-4] = False
    back = np.median(f[ring], axis=0)
    noise = float(np.percentile(np.abs(f[ring] - back).max(1), 99))
    tol = float(np.clip(noise + 8.0, FLOOD_MIN, FLOOD_MAX))
    if noise > 40:
        warn("the source picture's border is not one plain colour (it varies by %.0f): the animal's outline may be wrong" % noise)
    like = np.abs(f - back).max(2) <= tol                               # dots that look like background
    # the flood runs only through background at least 5 dots wide, so it cannot seep in between hairs
    core = ndimage.binary_erosion(like, structure=np.ones((5, 5), dtype=bool), border_value=1)
    lab, _ = ndimage.label(core)
    edge = np.unique(np.concatenate([lab[0], lab[-1], lab[:, 0], lab[:, -1]]))
    flood = np.isin(lab, edge[edge > 0])
    if flood.any():
        flood = ndimage.binary_dilation(flood, structure=np.ones((3, 3), dtype=bool), iterations=3, mask=like)
    animal = ndimage.binary_opening(~flood, structure=np.ones((3, 3), dtype=bool))
    animal = ndimage.binary_fill_holes(biggest_piece(animal))
    log("skin: outline by flooding the background in from the borders: background colour %s, tolerance %.0f, the animal covers %.1f%% of the picture"
        % (np.round(back).astype(int).tolist(), tol, 100.0 * animal.mean()))
    rows, cols = np.nonzero(animal.any(1))[0], np.nonzero(animal.any(0))[0]
    if len(rows) < 8 or len(cols) < 8:
        return animal
    # a ground shadow: grey, a little darker than the background, wide and thin, at the very bottom
    band = np.zeros(animal.shape, dtype=bool)
    band[int(rows[-1] - SHADOW_BAND * (rows[-1] - rows[0])):] = True
    darker = back.mean() - f.mean(2)
    grey = (f.max(2) - f.min(2)) <= (back.max() - back.min()) + 14
    cand = animal & band & (darker > 4) & (darker < 80) & grey
    wide = max(31, int(SHADOW_WIDE * (cols[-1] - cols[0])))
    strip = ndimage.binary_opening(cand, structure=np.ones((1, wide), dtype=bool))
    thick = ndimage.binary_opening(strip, structure=np.ones((SHADOW_THIN + 1, 1), dtype=bool))
    shadow = strip & ~thick
    if int(shadow.sum()) > 0:
        trimmed = ndimage.binary_fill_holes(biggest_piece(ndimage.binary_opening(animal & ~shadow, structure=np.ones((3, 3), dtype=bool))))
        if trimmed.sum() > 0.7 * animal.sum():
            log("skin: dropped a ground shadow of %d dots from the outline" % int(animal.sum() - trimmed.sum()))
            animal = trimmed
    return animal


# ---------------------------------------------------------------- parts of the body
def body_parts(bones):
    """For every bone: part = 0 if it lies on the mid-line (head, neck, trunk, tail), else a number of its
    own limb; pair = one number shared by a limb and its mirror twin on the other side (0 on the mid-line)."""
    n = len(bones)
    part = np.zeros(n, dtype=np.int64)
    for b in range(n):
        if int(bones[b]["side"]) == 0:
            continue
        root = b
        for _ in range(n):
            parent = int(bones[root]["parent"])
            if parent < 0 or int(bones[parent]["side"]) == 0:
                break
            root = parent
        part[b] = 1 + root
    pair = part.copy()
    roots = [r for r in range(n) if part[r] == 1 + r]
    done = set()
    for r in roots:
        if r in done:
            continue
        for q in roots:
            if q != r and q not in done and int(bones[q]["parent"]) == int(bones[r]["parent"]) \
                    and int(bones[q]["side"]) == -int(bones[r]["side"]):
                pair[part == 1 + q] = 1 + r
                done.update((r, q))
                break
    return part, pair


def bone_map(cam, raw_pts, bone, size):
    """For every dot of the picture: the bone of the nearest part of the model seen there (gaps take their neighbour's)."""
    u, v, depth = cam.dots(raw_pts)
    iu, iv = np.round(u).astype(int), np.round(v).astype(int)
    ok = np.nonzero((iu >= 0) & (iu < size) & (iv >= 0) & (iv < size))[0]
    grid = np.full((size, size), -1, dtype=np.int64)
    if len(ok) == 0:
        return np.zeros((size, size), dtype=np.int64)
    ok = ok[np.argsort(-depth[ok], kind="stable")]                      # furthest first: the nearest is written last and stays
    grid[iv[ok], iu[ok]] = bone[ok]
    idx = ndimage.distance_transform_edt(grid < 0, return_distances=False, return_indices=True)
    return grid[idx[0], idx[1]]


def part_borders(labels):
    """For every dot of the picture: 0 within PART_ERODE dots of a place where the part of the body changes, 1 well away."""
    border = np.zeros(labels.shape, dtype=bool)
    d = labels[:, 1:] != labels[:, :-1]
    border[:, 1:] |= d
    border[:, :-1] |= d
    d = labels[1:] != labels[:-1]
    border[1:] |= d
    border[:-1] |= d
    if not border.any():
        return np.ones(labels.shape, dtype=np.float32)
    away = ndimage.distance_transform_edt(~border)
    return smoothstep(PART_ERODE - 1.0, PART_ERODE + 1.0, away).astype(np.float32)


def spread(values, filled, sigma, only=None):
    """Blurs per-dot values (N or N x K) over the skin picture, counting painted dots only (and only those in 'only')."""
    weight = np.zeros(filled.shape)
    weight[filled] = 1.0 if only is None else only.astype(np.float64)
    den = np.maximum(ndimage.gaussian_filter(weight, sigma), 1e-6)
    vals = values.reshape(len(values), -1)
    out = np.zeros(vals.shape)
    for k in range(vals.shape[1]):
        g = np.zeros(filled.shape)
        g[filled] = vals[:, k] * weight[filled]
        out[:, k] = (ndimage.gaussian_filter(g, sigma) / den)[filled]
    return out.reshape(values.shape)


def soften(w, filled):
    """Pulls the edge of a painted region in a little and fades it, so no hard joins or stray flecks are left."""
    return np.minimum(w, smoothstep(0.3, 0.9, spread(w, filled, BLEND_SOFT)))


# ---------------------------------------------------------------- the whole job
def bake(V, F, N, full_v, full_c, dense, to_raw, rot, mirror_z, picture_path, mask_path, out_dir, ident, budget, log, warn,
         lead=None, bones=None, joints=None, weights=None):
    """Unwraps the lightened mesh (V, F, N: standard frame) and paints its skin picture.

    full_v, full_c: corners and colours of the model before lightening (standard frame); dense: measuring
    points on its surface; to_raw(points): standard -> raw; rot: the turn from raw to standard (rows);
    mirror_z: where the animal's mid-plane is (standard z); budget: the most bytes the picture file may take;
    lead: for every corner of V the bone that moves it most, bones: the bones (each with "parent" and "side");
    joints, weights: the four bones of every corner of V and their weights (0..255), used to draw the line
    between a limb and the body smoothly through the triangles instead of along their edges.
    Returns {"remap", "faces", "uv", "texture": {...}}; raises if the picture cannot be made.
    """
    log("skin: picture %d x %d, settings FACE %.2f..%.2f, DEPTH_EPS %.3f, MASK_SHRINK %d, SNAP_REACH %d, BLEND_SOFT %.1f, PART_ERODE %d, FLECK_TOL %d, FLECK_MAX %d, FIT_MIN %.2f"
        % (TEX_SIZE, TEX_SIZE, FACE_LO, FACE_HI, DEPTH_EPS, MASK_SHRINK, SNAP_REACH, BLEND_SOFT, PART_ERODE, FLECK_TOL, FLECK_MAX, FIT_MIN))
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
    view_dot = tri_view[face[filled]]                                   # which of the six views every dot is in
    if lead is not None and bones:
        part_of, pair_of = body_parts(bones)
        lead = np.asarray(lead).astype(np.int64)
        lead_dot = lead[remap][tri[np.arange(len(tri)), w.argmax(1)]]   # the bone that moves every dot most
        limbs = sorted(set(int(x) for x in part_of if x > 0))
        log("skin: %d bones, %d of them in %d limbs (a limb takes picture colour only from itself or its twin)"
            % (len(bones), int((part_of > 0).sum()), len(limbs)))
    else:
        part_of = pair_of = np.zeros(1, dtype=np.int64)
        lead_dot = np.zeros(len(P), dtype=np.int64)
        lead = None
    part_dot, pair_dot = part_of[lead_dot], pair_of[lead_dot]
    nb = len(part_of)
    # mid-line bones that are the same or joined (parent and child) may lend each other picture colour: head and neck
    # yes, head and chest no. A dot on the mid-line that a limb bone happens to lead counts as the bone the limb hangs from.
    near_bone = np.eye(nb, dtype=bool)
    mid_bone = np.arange(nb)
    if lead is not None:
        for b in range(nb):
            parent = int(bones[b]["parent"])
            if 0 <= parent < nb:
                near_bone[b, parent] = near_bone[parent, b] = True
            if part_of[b] > 0:
                up = int(bones[int(part_of[b]) - 1]["parent"])
                mid_bone[b] = up if 0 <= up < nb else 0
        if joints is not None and weights is not None and len(limbs):
            # which limb a dot belongs to is read from the blended bone weights, so the border between a leg and the
            # body is a smooth line (per corner it ran along triangle edges and left triangle-shaped flecks)
            pj = part_of[np.clip(np.asarray(joints).astype(np.int64), 0, nb - 1)]            # (corners, 4)
            wj = np.asarray(weights).astype(np.float64) / 255.0
            share_c = np.stack([((pj == limb) * wj).sum(1) for limb in limbs], axis=1)   # (corners, limbs)
            share_d = (share_c[remap][tri] * w[:, :, None]).sum(1)
            best = share_d.argmax(1)
            limb_ids = np.array(limbs, dtype=np.int64)
            part_dot = np.where(share_d[np.arange(len(P)), best] > 0.5, limb_ids[best], 0)
            pair_of_part = np.zeros(int(limb_ids.max()) + 1, dtype=np.int64)
            for limb in limbs:
                pair_of_part[limb] = pair_of[limb - 1]
            pair_dot = pair_of_part[part_dot]
            log("skin: dots in limbs (by blended bone weights): %d of %d" % (int((part_dot > 0).sum()), len(P)))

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
            log("skin: source picture %s (%d x %d); no outline file, so the outline is found in the picture itself" % (picture_path, rgb.shape[1], rgb.shape[0]))
            mask = animal_outline(rgb, log, warn)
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
                seen_bone = None
                if lead is not None:
                    _, at = cKDTree(V).query(dense)
                    seen_bone = bone_map(cam, raw_dense, lead[at], rgb.shape[0])
                    edge = part_borders(part_of[np.clip(seen_bone, 0, nb - 1)])
                    log("skin: %.1f%% of the picture's dots lie within %d dots of a border between two parts of the body and are not trusted"
                        % (100.0 * float((edge[mask] < 0.5).mean()) if mask.any() else 0.0, PART_ERODE))
                else:
                    edge = None
                pic = Picture(rgb, mask, cam, depth_map(cam, raw_dense, rgb.shape[0]), seen_bone, edge)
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
        n = len(P)
        raw_n = Nn @ rot
        # how nearly edge-on to the camera every dot's surface is (1 = edge-on: the picture would be stretched into streaks there)
        trust = smoothstep(FACE_LO, FACE_HI, np.abs(raw_n @ pic.cam.toward))
        edge_share = float((1.0 - trust).mean())
        # 1. straight from the picture
        direct, w_look = pic.look(to_raw(P), raw_n)
        w_a = soften(w_look, filled)
        # tint the model's own colours toward the picture's, so the joins do not show
        sure = w_a > 0.6
        if int(sure.sum()) > 500:
            gain = np.clip(direct[sure].mean(0) / np.maximum(own[sure].mean(0), 1.0), GAIN_LIMITS[0], GAIN_LIMITS[1])
            own = np.clip(own * gain, 0, 255)
            log("skin: the model's own colours are tinted by %s to match the picture" % np.round(gain, 2).tolist())

        # 2. straight through the animal. Places on the far side of the mid-plane are mirrored to the near side first.
        cam_z = float((pic.cam.toward @ rot.T)[2])                      # which standard side the camera is on
        far_side = (P[:, 2] - mirror_z) * (1.0 if cam_z >= 0 else -1.0) < 0
        Pm = P.copy()
        Pm[far_side, 2] = 2.0 * mirror_z - Pm[far_side, 2]
        col1, out1, bone1, edge1 = pic.through(to_raw(Pm))
        bone1 = np.clip(bone1, 0, nb - 1)
        # trusted only where the picture shows the same part: on the mid-line the same bone or one joined to it
        # (a muzzle takes from the head, not the chest), a limb itself or its twin; never edge-on, never on a border
        match1 = np.where(part_dot == 0, (part_of[bone1] == 0) & near_bone[mid_bone[lead_dot], bone1],
                          (part_of[bone1] > 0) & (pair_of[bone1] == pair_dot))
        w1 = match1 * edge1 * trust * (1.0 - smoothstep(0.5 * SNAP_REACH, SNAP_REACH, out1))
        # a far-side limb can also be seen itself in the picture (from its inner side): same limb, same fur
        col2, out2, bone2, edge2 = pic.through(to_raw(P))
        bone2 = np.clip(bone2, 0, nb - 1)
        w2 = far_side * (part_dot > 0) * (part_of[bone2] == part_dot) * edge2 * trust * (1.0 - smoothstep(0.5 * SNAP_REACH, SNAP_REACH, out2))
        w_b = w1 + (1.0 - w1) * w2
        through = (w1[:, None] * col1 + ((1.0 - w1) * w2)[:, None] * col2) / np.maximum(w_b, 1e-6)[:, None]
        w_b = soften(w_b, filled)
        w_pic = 1.0 - (1.0 - w_a) * (1.0 - w_b)                         # how much of each dot the picture paints, one way or the other
        from_pic = w_a[:, None] * direct + ((1.0 - w_a) * w_b)[:, None] * through
        col_pic = (from_pic / np.maximum(w_pic, 1e-6)[:, None]).astype(np.float32)

        # 2b. flecks: a small speck of mirrored or straight-through colour that does not fit the painted skin of the
        # same part around it (orange on a black leg, dark on a white muzzle) landed on the wrong part of the picture.
        # Dots that are a true mirror image of a place the camera sees (an eye, a nose) are never thrown out.
        Nm = Nn.copy()
        Nm[far_side, 2] *= -1.0
        _, w_true = pic.look(to_raw(Pm), Nm @ rot)
        cand = (w_pic >= 0.5) & (w_true < 0.5)
        odd = np.zeros(n, dtype=bool)
        for key in np.unique(pair_dot[cand]):
            givers = np.nonzero((w_pic >= 0.8) & (pair_dot == key))[0]
            if len(givers) < FILL_MIN:
                continue
            step = max(2, len(givers) // 20000)
            givers = givers[::step]
            k = int(min(len(givers), max(8, min(64, int(round(FLECK_AREA / float(step)))))))
            tree_k, cols_k = cKDTree(P[givers]), col_pic[givers]
            takers = np.nonzero(cand & (pair_dot == key))[0]
            for start in range(0, len(takers), 20000):
                t = takers[start:start + 20000]
                _, nn = tree_k.query(P[t], k=k)
                middle = np.median(cols_k[np.asarray(nn).reshape(len(t), k)], axis=1)
                odd[t] = np.abs(col_pic[t] - middle).max(1) > FLECK_TOL
        fleck, fleck_count, kept_count = np.zeros(n, dtype=bool), 0, 0
        if odd.any():
            grid = np.zeros(filled.shape, dtype=bool)
            grid[filled] = odd
            lab, _ = ndimage.label(grid, structure=np.ones((3, 3), dtype=int))
            sizes = np.bincount(lab.ravel())
            small = sizes <= FLECK_MAX
            small[0] = False
            fleck_count, kept_count = int(small.sum()), int(len(sizes) - 1 - small.sum())
            fleck = ndimage.binary_dilation(small[lab], structure=np.ones((3, 3), dtype=bool))[filled]
            keep = 1.0 - fleck
            w_a, w_b, w_pic, from_pic = w_a * keep, w_b * keep, w_pic * keep, from_pic * keep[:, None]
        fleck_dots = int(fleck.sum())
        log("skin: flecks: %d small specks (%d dots, %.2f%% of the skin) did not fit the painted skin around them and were thrown out; "
            "%d larger odd patches were kept (markings)" % (fleck_count, fleck_dots, 100.0 * fleck_dots / max(n, 1), kept_count))
        painted = w_pic >= 0.8

        # 3. everything the picture does not paint (edge-on skin, borders, flecks, hidden places) takes a smooth blend
        # of the nearest painted skin of the same part of the body: measured in 3D, with the left and right sides
        # folded onto each other, so the result is the same on both sides and runs on over the back and the face.
        w_c, fill = np.zeros(n), np.zeros((n, 3))
        need = w_pic < 0.999
        Pf = P.copy()
        Pf[:, 2] = mirror_z + np.abs(Pf[:, 2] - mirror_z)
        for keys in (pair_dot, np.zeros(n, dtype=np.int64)):            # first its own part; failing that, any painted skin
            for b in np.unique(keys[need & (w_c == 0)]):
                givers = np.nonzero(painted & (keys == b))[0]
                if len(givers) < FILL_MIN:
                    continue
                givers = givers[:: max(1, len(givers) // 30000)]
                takers = np.nonzero(need & (keys == b) & (w_c == 0))[0]
                k = min(FILL_NEIGHBOURS, len(givers))
                part_tree, cols_b = cKDTree(Pf[givers]), col_pic[givers].astype(np.float64)
                for start in range(0, len(takers), 40000):
                    t = takers[start:start + 40000]
                    dist, nn = part_tree.query(Pf[t], k=k)
                    dist, nn = np.asarray(dist).reshape(len(t), k), np.asarray(nn).reshape(len(t), k)
                    pull = 1.0 / (dist + FILL_NEAR) ** 2
                    fill[t] = (cols_b[nn] * pull[:, :, None]).sum(1) / pull.sum(1, keepdims=True)
                    w_c[t] = 1.0
        if w_c.any():
            have = w_c > 0
            fill = spread(fill, filled, 2.0, only=have)                 # no hard steps between neighbouring fills
            light = own.mean(1)
            detail = np.clip(light / np.maximum(spread(light, filled, 4.0), 1.0), FILL_DETAIL[0], FILL_DETAIL[1])
            fill = np.clip(fill * detail[:, None], 0, 255)              # keeps the model's own light-and-dark pattern

        rest = w_c[:, None] * fill + (1.0 - w_c[:, None]) * own
        colour = from_pic + (1.0 - w_pic[:, None]) * rest

        shares = np.stack([w_a, (1.0 - w_a) * w_b, (1.0 - w_pic) * w_c], axis=1)
        shares = np.concatenate([shares, 1.0 - shares.sum(1, keepdims=True)], axis=1)
        names = ("seen in the picture", "picture mirrored / straight through", "blended from the nearest painted skin", "model's own colour", "edge-on to the camera")
        log("skin: where the colour comes from, per view (%s):" % " / ".join(names))
        for k in range(6):
            sel = view_dot == k
            if sel.any():
                log("skin:   %-10s %6d dots: %s / %3.0f%%" % (VIEW_NAMES[k], int(sel.sum()), " / ".join("%3.0f%%" % (100.0 * x) for x in shares[sel].mean(0)),
                                                         100.0 * float((1.0 - trust[sel]).mean())))
        total = shares.mean(0)
        log("skin:   %-10s %6d dots: %s / %3.0f%%" % ("all", n, " / ".join("%3.0f%%" % (100.0 * x) for x in total), 100.0 * edge_share))
        log("skin: colour comes %.0f%% from the picture, %.0f%% from the picture mirrored or straight through, %.0f%% from blends of nearby painted skin, %.0f%% from the model's own colours"
            % (total[0] * 100, total[1] * 100, total[2] * 100, total[3] * 100))
        log("skin: %.0f%% of the dots are edge-on to the camera (not painted by stretching the picture)" % (100.0 * edge_share))
        if total[0] + total[1] < 0.45:
            warn("only %.0f%% of the skin is painted from the picture itself (the rest is blended from it): see the per-view lines above" % (100.0 * (total[0] + total[1])))
        source = "the source picture (seen, mirrored or straight through), blends of it over edge-on skin, and the model's own colours"
        fit.update({"used": True, "fromPicture": round(float(total[0]), 3), "fromMirror": round(float(total[1]), 3),
                    "fromFill": round(float(total[2]), 3), "fromOwn": round(float(total[3]), 3),
                    "edgeOn": round(edge_share, 3), "flecks": fleck_count, "fleckDots": fleck_dots})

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
