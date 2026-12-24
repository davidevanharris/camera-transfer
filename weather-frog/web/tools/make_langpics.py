"""The one definition of every Language Animals picture that is drawn in code.

    python3 tools/make_langpics.py                 writes the table into js/langpics.js and
                                                   ../WeatherFrog/Core/LanguagePics.swift (only the lines between
                                                   PICTURES-BEGIN and PICTURES-END change)
    python3 tools/make_langpics.py --check         says whether both files already hold this table; writes nothing
    python3 tools/make_langpics.py --sheet a.png [name ...]   also draws a rough contact sheet (no libraries needed)
    python3 tools/make_langpics.py --small a.png [name ...]   the same at about 75 px a picture, as a child sees it

To change a picture, change it here and run this; tests/test_langpics.py checks the result."""
import math, struct, sys, zlib
from pathlib import Path
PALETTE = {
 "sky": "#bfe3f7", "day": "#6fb1e6", "night": "#27355f", "storm": "#5b6b84", "mist": "#c9d3dd", "cream": "#fdf1d3",
 "mint": "#dcf1de", "blush": "#fde3e6", "dawn": "#fddcae",
 "white": "#ffffff", "ink": "#2c3442", "grey": "#8d939c", "sun": "#f7b500", "moon": "#ffe9a8", "orange": "#f08a24",
 "red": "#e24a3b", "pink": "#f48fb1", "green": "#3aa857", "dkgreen": "#1f7a44", "blue": "#2f7fd9", "ltblue": "#8ccdf5",
 "purple": "#8e5bc4", "brown": "#8a5a38", "tan": "#d9a066", "sand": "#f0cfa0",
}
def n(v):
    s = ("%.1f" % v).rstrip("0").rstrip(".")
    return "0" if s in ("-0", "") else s
def col(c): return c if c else "-"
def C(cx, cy, r, fill=None, stroke=None, sw=0): return "c %s %s %s %s %s %s" % (n(cx), n(cy), n(r), col(fill), col(stroke), n(sw))
def E(cx, cy, rx, ry, fill=None, stroke=None, sw=0): return "e %s %s %s %s %s %s %s" % (n(cx), n(cy), n(rx), n(ry), col(fill), col(stroke), n(sw))
def R(x, y, w, h, rad, fill=None, stroke=None, sw=0): return "r %s %s %s %s %s %s %s %s" % (n(x), n(y), n(w), n(h), n(rad), col(fill), col(stroke), n(sw))
def P(pts, closed=0, fill=None, stroke=None, sw=0): return "p %d %s %s %s %s" % (closed, col(fill), col(stroke), n(sw), " ".join("%s,%s" % (n(x), n(y)) for x, y in pts))
def L(x1, y1, x2, y2, stroke, sw): return P([(x1, y1), (x2, y2)], 0, None, stroke, sw)
def A(cx, cy, r, a0, a1, stroke, sw): return "a %s %s %s %s %s %s %s" % (n(cx), n(cy), n(r), n(a0), n(a1), stroke, n(sw))
def plate(c): return R(0, 0, 100, 100, 0, c)
def polar(cx, cy, r, deg): return (cx + r * math.cos(math.radians(deg)), cy + r * math.sin(math.radians(deg)))
def rays(cx, cy, r0, r1, count, colr, sw, start=0, span=360):
    out = []
    for i in range(count):
        d = start + span * i / (count if span == 360 else max(1, count - 1))
        (x1, y1), (x2, y2) = polar(cx, cy, r0, d), polar(cx, cy, r1, d)
        out.append(L(x1, y1, x2, y2, colr, sw))
    return out
def star(cx, cy, ro, ri, colr):
    pts = [polar(cx, cy, ro if i % 2 == 0 else ri, -90 + i * 36) for i in range(10)]
    return P(pts, 1, colr, colr, 2)
def cloud(cx, cy, s, colr):
    return [C(cx - 16 * s, cy + 4 * s, 12 * s, colr), C(cx, cy - 6 * s, 17 * s, colr), C(cx + 17 * s, cy + 3 * s, 13 * s, colr), R(cx - 26 * s, cy + 2 * s, 54 * s, 14 * s, 7 * s, colr)]
def flake(cx, cy, r, colr, sw):
    return [L(*polar(cx, cy, r, d), *polar(cx, cy, r, d + 180), colr, sw) for d in (0, 60, 120)]
def heart(cx, cy, s, colr):
    return [C(cx - 7 * s, cy - 5 * s, 8 * s, colr), C(cx + 7 * s, cy - 5 * s, 8 * s, colr),
            P([(cx - 14 * s, cy - 1 * s), (cx + 14 * s, cy - 1 * s), (cx, cy + 15 * s)], 1, colr, colr, 2 * s)]
def paw(cx, cy, s, fur="tan", pad="pink"):
    out = [C(cx, cy + 8 * s, 19 * s, fur)]
    for dx, dy in ((-20, -8), (-7, -19), (7, -19), (20, -8)):
        out += [C(cx + dx * s, cy + dy * s, 8 * s, fur), C(cx + dx * s, cy + dy * s, 4 * s, pad)]
    out.append(E(cx, cy + 10 * s, 10 * s, 8 * s, pad))
    return out
def thermo(x, level, colr):
    return [R(x - 8, 12, 16, 60, 8, "white", "ink", 3), C(x, 76, 13, "white", "ink", 3), C(x, 76, 9, colr),
            R(x - 3.5, level, 7, 76 - level, 3.5, colr)]
def face(fur="tan"):
    return [C(27, 30, 12, fur), C(73, 30, 12, fur), C(50, 54, 30, fur)]

PICS = {}
# ---- weather ----
PICS["sun"] = [plate("sky"), C(50, 50, 20, "sun")] + rays(50, 50, 29, 39, 8, "sun", 6)
PICS["moon"] = [plate("night"), C(46, 50, 26, "moon"), C(59, 41, 22, "night"), star(74, 68, 7, 3, "white"), C(24, 22, 2.5, "white"), C(80, 26, 2, "white")]
PICS["star"] = [plate("night"), star(50, 52, 32, 14, "sun"), C(18, 22, 2.5, "white"), C(84, 30, 2, "white"), C(22, 80, 2, "white")]
PICS["cloud"] = [plate("sky")] + cloud(49, 52, 1.5, "white")
PICS["rain"] = [plate("sky")] + cloud(49, 36, 1.3, "white") + [L(30, 64, 25, 80, "blue", 6), L(50, 64, 45, 80, "blue", 6), L(70, 64, 65, 80, "blue", 6)]
PICS["snow"] = [plate("day")] + cloud(49, 34, 1.3, "white") + [C(28, 68, 5, "white"), C(50, 76, 5, "white"), C(72, 68, 5, "white"), C(39, 88, 4, "white"), C(61, 88, 4, "white")]
PICS["wind"] = [plate("sky"), L(22, 36, 52, 36, "blue", 6), A(52, 27, 9, -150, 90, "blue", 6), L(12, 54, 70, 54, "blue", 6), A(70, 45, 9, -150, 90, "blue", 6),
                L(28, 70, 56, 70, "blue", 6), A(56, 79, 9, -90, 150, "blue", 6)]
PICS["storm"] = [plate("storm")] + cloud(49, 32, 1.3, "mist") + [P([(54, 50), (36, 72), (50, 72), (42, 92), (66, 64), (52, 64), (60, 50)], 1, "sun", "sun", 2),
                 L(24, 62, 20, 76, "ltblue", 5), L(80, 62, 76, 76, "ltblue", 5)]
PICS["fog"] = [plate("mist")] + cloud(49, 30, 1.2, "white") + [L(16, 60, 84, 60, "grey", 6), L(26, 74, 74, 74, "grey", 6), L(16, 88, 84, 88, "grey", 6)]
PICS["rainbow"] = [plate("sky"), A(50, 72, 38, 180, 360, "red", 7), A(50, 72, 31, 180, 360, "sun", 7), A(50, 72, 24, 180, 360, "green", 7), A(50, 72, 17, 180, 360, "blue", 7),
                   C(14, 76, 9, "white"), C(26, 78, 8, "white"), C(86, 76, 9, "white"), C(74, 78, 8, "white")]
PICS["hot"] = [plate("cream")] + thermo(38, 24, "red") + [C(74, 34, 11, "sun")] + rays(74, 34, 16, 22, 8, "sun", 4)
PICS["cold"] = [plate("sky")] + thermo(38, 60, "blue") + flake(74, 34, 14, "blue", 4)
# ---- clothes ----
def coat(colr, trim):
    return [L(33, 32, 17, 64, colr, 15), L(67, 32, 83, 64, colr, 15), P([(31, 26), (69, 26), (73, 84), (27, 84)], 1, colr, colr, 6),
            P([(40, 24), (50, 38), (60, 24)], 1, trim, trim, 3), L(50, 38, 50, 86, trim, 3)]
PICS["coat"] = [plate("cream")] + coat("blue", "ltblue") + [C(57, 50, 2.5, "ink"), C(57, 62, 2.5, "ink"), C(57, 74, 2.5, "ink")]
PICS["raincoat"] = [plate("sky"), C(50, 22, 15, "sun"), C(50, 25, 9, "sky")] + coat("sun", "orange") + [L(12, 14, 9, 24, "blue", 4), L(88, 12, 85, 22, "blue", 4), L(90, 74, 87, 84, "blue", 4), L(12, 78, 9, 88, "blue", 4)]
def boot(x):
    return [R(x, 20, 18, 46, 5, "green"), R(x, 50, 31, 20, 9, "green"), R(x - 2, 66, 35, 7, 3, "ink"), R(x, 20, 18, 7, 3, "dkgreen")]
PICS["boots"] = [plate("cream")] + boot(14) + boot(54)
def glove(x, d):
    out = [R(x - 12, 44, 24, 30, 8, "purple"), R(x - 12, 70, 24, 9, 3, "pink")]
    for fx, top in ((-9, 28), (-3, 23), (3, 23), (9, 28)):
        out.append(L(x + fx * d, 48, x + fx * d, top, "purple", 6.5))
    out.append(L(x + 11 * d, 60, x + 16.5 * d, 51, "purple", 7))
    return out
PICS["gloves"] = [plate("cream")] + glove(28, 1) + glove(72, -1)
def shoe(x, y):
    return [P([(x + 3, y + 22), (x + 3, y + 4), (x + 15, y + 4), (x + 25, y + 13), (x + 40, y + 16), (x + 44, y + 22)], 1, "red", "red", 6),
            R(x, y + 22, 48, 7, 3.5, "white", "ink", 2.5), L(x + 17, y + 9, x + 23, y + 4, "white", 3), L(x + 22, y + 13, x + 28, y + 8, "white", 3)]
PICS["shoes"] = [plate("cream")] + shoe(10, 16) + shoe(40, 54)
# ---- body (a plain animal, the part drawn large) ----
PICS["head"] = [plate("cream")] + face() + [C(27, 30, 6, "pink"), C(73, 30, 6, "pink"), C(39, 50, 4, "ink"), C(61, 50, 4, "ink"), E(50, 61, 6, 4, "ink"), A(50, 62, 10, 35, 145, "ink", 3)]
PICS["eyes"] = [plate("cream"), C(50, 50, 46, "tan"), C(31, 48, 17, "white"), C(69, 48, 17, "white"), C(34, 50, 9, "ink"), C(66, 50, 9, "ink"), C(37, 46, 3, "white"), C(69, 46, 3, "white")]
PICS["ears"] = [plate("cream"), C(26, 34, 21, "tan"), C(74, 34, 21, "tan"), C(26, 34, 12, "pink"), C(74, 34, 12, "pink"), C(50, 70, 30, "sand")]
PICS["nose"] = [plate("cream"), C(50, 46, 44, "sand"), E(50, 60, 30, 24, "tan"), E(50, 50, 16, 11, "ink"), E(45, 47, 4, 2.5, "white"), L(50, 60, 50, 70, "ink", 3)]
PICS["mouth"] = [plate("cream"), C(50, 42, 46, "tan"), E(50, 58, 28, 22, "ink"), R(18, 30, 64, 28, 0, "tan"), E(50, 72, 14, 8, "pink"), L(22, 58, 78, 58, "ink", 4), C(33, 26, 4.5, "ink"), C(67, 26, 4.5, "ink")]
# legs: a bird's two long legs with three-toed feet, under a hint of its round body.
def birdleg(x):
    return [L(x, 38, x, 76, "orange", 6), L(x, 76, x - 13, 87, "orange", 5), L(x, 76, x, 90, "orange", 5), L(x, 76, x + 13, 87, "orange", 5)]
PICS["legs"] = [plate("mint"), E(50, 12, 40, 30, "blue"), E(50, 6, 26, 24, "ltblue")] + birdleg(34) + birdleg(66)
# tail: the back half of a red panda, its long ringed tail lifted.
def ring(cx, cy, r, deg, half, colr, sw):
    return L(*polar(cx, cy, r - half, deg), *polar(cx, cy, r + half, deg), colr, sw)
PICS["tail"] = [plate("mint"), L(6, 70, 6, 84, "brown", 11), L(28, 72, 28, 84, "brown", 11), E(5, 88, 9, 5, "ink"), E(29, 88, 9, 5, "ink"),
                A(42, 20, 40, -8, 90, "orange", 16), E(10, 56, 34, 21, "orange")] + [ring(42, 20, 40, d, 5, "brown", 6) for d in (-6, 13, 32, 51, 70)]
# wings: a pair of white feathered bird wings, spread, with nothing between them.
def wing(d):
    x = lambda v: 50 + d * v
    out = []
    for y0, tx, ty in ((60, 22, 74), (57, 33, 64), (53, 41, 50), (49, 45, 34), (45, 45, 17)):
        out += [L(x(7), y0, x(tx), ty, "blue", 12.5), L(x(7), y0, x(tx), ty, "white", 9.5)]
    return out
PICS["wings"] = [plate("day")] + wing(-1) + wing(1)
PICS["beak"] = [plate("sky"), C(40, 52, 28, "blue"), P([(62, 40), (92, 52), (62, 62)], 1, "orange", "orange", 4), L(64, 52, 88, 52, "brown", 2.5), C(48, 44, 6, "white"), C(50, 44, 3, "ink")]
# fur: a fluffy round animal, its coat standing out in soft tufts.
PICS["fur"] = [plate("cream"), C(50, 54, 27, "brown")] + [L(*polar(50, 54, 22, i * 18), *polar(50, 54, 36, i * 18 + 14), "brown", 8) for i in range(20)] + \
              [A(x, y, 7, 20, 100, "tan", 3.5) for x, y in ((30, 44), (46, 30), (64, 36), (26, 62), (70, 58), (38, 70), (58, 72))] + \
              [C(42, 54, 3.5, "ink"), C(58, 54, 3.5, "ink"), E(50, 62, 4, 3, "ink")]
# ---- nature ----
PICS["leaf"] = [plate("mint"), P([(26, 74), (23, 52), (33, 33), (52, 23), (77, 23), (77, 48), (67, 67), (48, 77)], 1, "green", "green", 8),
                L(16, 84, 70, 30, "dkgreen", 4), L(40, 60, 40, 44, "dkgreen", 3), L(40, 60, 56, 60, "dkgreen", 3), L(54, 46, 54, 34, "dkgreen", 3), L(54, 46, 66, 46, "dkgreen", 3)]
PICS["flower"] = [plate("mint"), L(50, 92, 50, 52, "dkgreen", 5), E(38, 78, 10, 5, "green"), E(62, 70, 10, 5, "green")] + \
                 [C(*polar(50, 38, 15, -90 + i * 72), 11, "pink") for i in range(5)] + [C(50, 38, 9, "sun")]
PICS["sky"] = [plate("day"), C(80, 20, 15, "sun")] + cloud(36, 40, 0.9, "white") + cloud(62, 72, 0.7, "white") + [P([(14, 74), (20, 68), (26, 74)], 0, None, "ink", 2.5), P([(28, 84), (33, 79), (38, 84)], 0, None, "ink", 2.5)]
# ---- hello ----
wave = lambda cx, cy, r: [A(cx, cy, r, 155, 195, "ink", 4), A(cx, cy, r + 9, 162, 188, "ink", 4), A(cx, cy, r, -15, 25, "ink", 4), A(cx, cy, r + 9, -8, 18, "ink", 4)]
PICS["hi"] = [plate("blush")] + paw(50, 50, 1.0) + wave(50, 50, 34)
# bye: an animal seen from behind, walking away down a path and waving.
PICS["bye"] = [plate("sky"), R(0, 64, 100, 36, 0, "green"), P([(22, 100), (70, 100), (52, 64), (40, 64)], 1, "sand", "sand", 2),
               L(38, 76, 38, 88, "tan", 10), L(54, 76, 54, 88, "tan", 10), L(33, 52, 26, 66, "tan", 8), L(59, 52, 75, 34, "tan", 8), C(76, 32, 7, "tan"),
               E(46, 60, 17, 19, "tan"), C(46, 72, 4.5, "sand"), C(35, 21, 6.5, "tan"), C(57, 21, 6.5, "tan"), C(46, 32, 15, "tan"),
               A(76, 32, 13, -60, 10, "ink", 3.5), A(76, 32, 20, -50, 0, "ink", 3.5)]
PICS["please"] = [plate("blush"), L(35, 84, 32, 98, "blue", 22), L(65, 84, 68, 98, "blue", 22), L(45.5, 24, 38, 70, "tan", 17), L(54.5, 24, 62, 70, "sand", 17),
                  L(50, 20, 50, 76, "brown", 2.5), star(82, 22, 8, 3.5, "sun"), star(16, 26, 6, 2.5, "sun")]
PICS["thanks"] = [plate("cream"), R(12, 14, 76, 56, 18, "white", "ink", 3), P([(30, 68), (26, 88), (46, 69)], 1, "white", "ink", 3), R(27, 60, 22, 9, 0, "white")] + heart(50, 40, 1.15, "red")
# welcome: an open door, warm light inside and a heart in the doorway.
PICS["welcome"] = [plate("mint"), R(32, 14, 44, 74, 5, "moon", "brown", 6), P([(32, 14), (12, 24), (12, 94), (32, 88)], 1, "brown", "brown", 4), C(18, 58, 3, "sun"),
                   R(26, 88, 56, 8, 4, "orange")] + heart(54, 46, 1.0, "red")
PICS["yes"] = [plate("mint"), C(50, 50, 34, "green"), P([(33, 52), (45, 64), (68, 38)], 0, None, "white", 9)]
PICS["no"] = [plate("blush"), C(50, 50, 34, "red"), L(37, 37, 63, 63, "white", 9), L(63, 37, 37, 63, "white", 9)]
PICS["goodmorning"] = [plate("dawn"), C(50, 66, 22, "sun")] + rays(50, 66, 31, 42, 7, "orange", 6, start=-165, span=150) + [E(50, 104, 80, 40, "green")]
PICS["goodnight"] = [plate("night"), C(60, 36, 20, "moon"), C(70, 29, 17, "night"), star(24, 26, 7, 3, "white"), star(82, 60, 5, 2, "white"), C(40, 14, 2, "white"), C(16, 54, 2, "white"),
                     E(50, 106, 80, 36, "storm"), R(26, 68, 48, 14, 7, "ltblue"), C(34, 66, 7, "white")]
# seeyou: two paws apart, and the day running from sun to moon above them: later.
PICS["seeyou"] = [plate("day"), C(18, 30, 10, "sun")] + rays(18, 30, 14, 18, 6, "sun", 3) + [C(82, 30, 11, "moon"), C(87, 26, 9, "day")] + \
                 [C(*polar(50, 50, 38, d), 2.4, "white") for d in (240, 255, 270, 285, 300)] + paw(27, 72, 0.6) + paw(73, 72, 0.6)

WEATHER = ["sun", "moon", "star", "cloud", "rain", "snow", "wind", "storm", "fog", "rainbow", "hot", "cold"]
# word id -> new icon, for web/data/lang/*.json
ICONS = {k: "pic:" + k for k in ["coat", "raincoat", "boots", "gloves", "shoes", "leaf", "flower", "sky", "hi", "bye", "please", "thanks", "welcome", "yes", "no", "seeyou",
                                 "head", "eyes", "ears", "nose", "mouth", "legs", "tail", "wings", "beak", "fur", "goodmorning", "goodnight"]}
def strings(): return {k: ";".join(v) for k, v in PICS.items()}


# ---- writing the two tables ----
ROOT = Path(__file__).resolve().parent.parent
FILES = [(ROOT / "js" / "langpics.js", '  %s: "%s"'), (ROOT.parent / "WeatherFrog" / "Core" / "LanguagePics.swift", '  "%s": "%s"')]
BEGIN, END = "// PICTURES-BEGIN\n", "// PICTURES-END"
def write_tables(check=False):
    sp = strings()
    for k, v in sp.items():
        assert '"' not in v and "\\" not in v and "<" not in v, k
    same = True
    for path, row in FILES:
        text = path.read_text(encoding="utf-8")
        assert text.count(BEGIN) == 1 and text.count(END) == 1, path
        i, j = text.index(BEGIN) + len(BEGIN), text.index(END)
        new = text[:i] + ",\n".join(row % kv for kv in sp.items()) + ",\n" + text[j:]
        if new != text:
            same = False
            if not check:
                path.write_bytes(new.encode("utf-8"))
        print(path.name, "already up to date" if new == text else ("differs" if check else "written"))
    print(len(sp), "pictures", sum(len(v.split(";")) for v in sp.values()), "shapes")
    return same


# ---- a rough picture of the pictures, to look at ----
def _rgb(name): h = PALETTE[name]; return tuple(int(h[i:i + 2], 16) for i in (1, 3, 5))
def _segd(px, py, x1, y1, x2, y2):
    dx, dy = x2 - x1, y2 - y1; l2 = dx * dx + dy * dy
    t = 0 if l2 == 0 else max(0, min(1, ((px - x1) * dx + (py - y1) * dy) / l2))
    return math.hypot(px - x1 - t * dx, py - y1 - t * dy)
def _inpoly(px, py, pts):
    c = False; j = len(pts) - 1
    for i in range(len(pts)):
        (xi, yi), (xj, yj) = pts[i], pts[j]
        if (yi > py) != (yj > py) and px < (xj - xi) * (py - yi) / (yj - yi) + xi: c = not c
        j = i
    return c
def render(spec, S=3):
    W = 100 * S; img = [[(255, 255, 255)] * W for _ in range(W)]
    def paint(test, colr, box):
        c = _rgb(colr)
        x0, y0, x1, y1 = (max(0, min(W, int(v * S) + d)) for v, d in zip(box, (-1, -1, 2, 2)))
        for y in range(y0, y1):
            row = img[y]; py = (y + .5) / S
            for x in range(x0, x1):
                if test((x + .5) / S, py): row[x] = c
    for sh in spec.split(";"):
        t = sh.split(" "); k = t[0]
        if k == "c":
            cx, cy, r = map(float, t[1:4]); fill, stroke, sw = t[4], t[5], float(t[6]); box = (cx - r, cy - r, cx + r, cy + r)
            f = lambda x, y: math.hypot(x - cx, y - cy) <= r; s = lambda x, y: abs(math.hypot(x - cx, y - cy) - r) <= sw / 2
        elif k == "e":
            cx, cy, rx, ry = map(float, t[1:5]); fill, stroke, sw = t[5], t[6], float(t[7]); box = (cx - rx, cy - ry, cx + rx, cy + ry)
            f = lambda x, y: ((x - cx) / rx) ** 2 + ((y - cy) / ry) ** 2 <= 1
            s = lambda x, y: ((x - cx) / (rx + sw / 2)) ** 2 + ((y - cy) / (ry + sw / 2)) ** 2 <= 1 < ((x - cx) / max(.01, rx - sw / 2)) ** 2 + ((y - cy) / max(.01, ry - sw / 2)) ** 2
        elif k == "r":
            x0, y0, w, h, rad = map(float, t[1:6]); fill, stroke, sw = t[6], t[7], float(t[8]); box = (x0, y0, x0 + w, y0 + h)
            rad = min(rad, w / 2, h / 2)
            def d(x, y, x0=x0, y0=y0, w=w, h=h, rad=rad):
                qx = abs(x - (x0 + w / 2)) - (w / 2 - rad); qy = abs(y - (y0 + h / 2)) - (h / 2 - rad)
                return math.hypot(max(qx, 0), max(qy, 0)) + min(max(qx, qy), 0) - rad
            f = lambda x, y: d(x, y) <= 0; s = lambda x, y: abs(d(x, y)) <= sw / 2
        elif k == "p":
            closed, fill, stroke, sw = int(t[1]), t[2], t[3], float(t[4]); pts = [tuple(map(float, q.split(","))) for q in t[5:]]
            segs = list(zip(pts, pts[1:])) + ([(pts[-1], pts[0])] if closed else [])
            box = (min(p[0] for p in pts), min(p[1] for p in pts), max(p[0] for p in pts), max(p[1] for p in pts))
            f = lambda x, y: _inpoly(x, y, pts); s = lambda x, y: any(_segd(x, y, *a, *b) <= sw / 2 for a, b in segs)
        else:
            cx, cy, r, a0, a1 = map(float, t[1:6]); fill, stroke, sw = "-", t[6], float(t[7]); box = (cx - r, cy - r, cx + r, cy + r)
            m = max(2, int((a1 - a0) / 4)); pts = [polar(cx, cy, r, a0 + (a1 - a0) * i / m) for i in range(m + 1)]
            segs = list(zip(pts, pts[1:])); s = lambda x, y: any(_segd(x, y, *a, *b) <= sw / 2 for a, b in segs)
        g = sw / 2 + 1
        box = (box[0] - g, box[1] - g, box[2] + g, box[3] + g)
        if fill != "-": paint(f, fill, box)
        if stroke != "-" and sw > 0: paint(s, stroke, box)
    return img
def _png(path, rows):
    h, w = len(rows), len(rows[0]); raw = b"".join(b"\0" + bytes(v for px in r for v in px) for r in rows)
    ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b""))
def sheet(path, names, small=False, cols=7):
    sp = strings(); names = names or list(PICS); cols = min(cols, len(names)); W = 75 if small else 300; G = 12
    out = [[(120, 120, 120)] * (cols * (W + G) + G) for _ in range(((len(names) + cols - 1) // cols) * (W + G) + G)]
    for i, name in enumerate(names):
        im = render(sp[name])
        if small:  # 300 px averaged down to 75, so thin lines look as thin as they will on a card
            im = [[tuple(sum(im[y * 4 + b][x * 4 + a][c] for a in range(4) for b in range(4)) // 16 for c in range(3)) for x in range(75)] for y in range(75)]
        ox, oy = G + (i % cols) * (W + G), G + (i // cols) * (W + G)
        for y in range(W): out[oy + y][ox:ox + W] = im[y]
    _png(path, out)
    print("sheet:", path, len(names), "pictures")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] in (["--sheet"], ["--small"]):
        sheet(args[1], args[2:], small=args[0] == "--small")
    elif args == ["--check"]:
        sys.exit(0 if write_tables(check=True) else 1)
    else:
        write_tables()
