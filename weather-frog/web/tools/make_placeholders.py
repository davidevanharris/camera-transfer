#!/usr/bin/env python3
"""Makes clearly labelled PLACEHOLDER art so the app works before the real drawings arrive.

    python3 tools/make_placeholders.py [--force]

For each animal in data/animals.json: sprites/<id>.webp, an atlas of 5 x 2 square cells (256 px), transparent.
Each cell is a soft coloured blob with its cell number and a word, so the cell mapping can be seen and tested:
  0 rest · 1 move A · 2 move B · 3 eat · 4 special · 5 sleep · 6 sun hat · 7 leaf · 8 scarf · 9 nightcap
Movement cells (1 and 2) have an arrow pointing right, so mirroring is visible.

For each landscape in data/landscapes.json: sprites/land-<id>.webp, 1200 x 800 (3:2). The top third is transparent
(the app draws the sky there), then simple hills, and 4 numbered markers at the hidden spots' x positions.

Files this script made are listed in sprites/placeholders.json. Running it again only replaces those files (and
makes missing ones), so real drawings dropped into sprites/ are never overwritten unless you pass --force.
It also deletes sprites/*.webp files whose animal or landscape is no longer in the data."""
import json, sys, zlib
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT = Path(__file__).resolve().parent.parent
SPRITES = ROOT / "sprites"
MANIFEST = SPRITES / "placeholders.json"
CELL = 256
WORDS = ["rest", "move A", "move B", "eat", "special", "sleep", "sun hat", "leaf", "scarf", "nightcap"]
FONT_PATHS = ["/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf"]


def font(size):
    for p in FONT_PATHS:
        if Path(p).exists():
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def hue_color(key, s=0.55, v=0.85, lo=0, span=360):
    import colorsys
    h = (lo + zlib.crc32(key.encode()) % span) / 360
    r, g, b = colorsys.hsv_to_rgb(h, s, v)
    return int(r * 255), int(g * 255), int(b * 255)


def centered(d, xy, text, f, fill, stroke=None):
    box = d.textbbox((0, 0), text, font=f)
    w, h = box[2] - box[0], box[3] - box[1]
    d.text((xy[0] - w / 2 - box[0], xy[1] - h / 2 - box[1]), text, font=f, fill=fill,
           stroke_width=3 if stroke else 0, stroke_fill=stroke)


def atlas(animal):
    img = Image.new("RGBA", (CELL * 5, CELL * 2), (0, 0, 0, 0))
    base = hue_color(animal["id"])
    big, small, tiny = font(72), font(30), font(17)
    for i in range(10):
        cx, cy = (i % 5) * CELL, (i // 5) * CELL
        blob = Image.new("RGBA", (CELL, CELL), (0, 0, 0, 0))
        bd = ImageDraw.Draw(blob)
        # Feet at the bottom of the cell, like the real drawings. Sleep is low and wide.
        if i == 5:
            bd.ellipse((28, 150, 228, 246), fill=base + (235,))
        else:
            bd.ellipse((40, 44, 216, 246), fill=base + (235,))
        blob = blob.filter(ImageFilter.GaussianBlur(2))
        img.alpha_composite(blob, (cx, cy))
        d = ImageDraw.Draw(img)
        d.ellipse((cx + 40, cy + 44, cx + 216, cy + 246) if i != 5 else (cx + 28, cy + 150, cx + 228, cy + 246), outline=(30, 30, 30, 200), width=3)
        centered(d, (cx + 128, cy + 120 if i != 5 else cy + 186), str(i), big, (255, 255, 255, 255), (30, 30, 30, 255))
        centered(d, (cx + 128, cy + 30), WORDS[i], small, (20, 20, 20, 255), (255, 255, 255, 255))
        if i in (1, 2):  # faces right
            y = cy + 200
            d.line((cx + 80, y, cx + 176, y), fill=(20, 20, 20, 255), width=8)
            d.polygon([(cx + 176, y - 18), (cx + 206, y), (cx + 176, y + 18)], fill=(20, 20, 20, 255))
        if i >= 6:  # a hint of the accessory
            col = {6: (250, 214, 74), 7: (60, 150, 70), 8: (210, 60, 60), 9: (90, 90, 200)}[i]
            d.rounded_rectangle((cx + 84, cy + 50, cx + 172, cy + 74), radius=10, fill=col + (255,), outline=(30, 30, 30, 255), width=2)
        name = animal["common"]
        centered(d, (cx + 128, cy + 236 if i != 5 else cy + 136), (name[:22] + "…") if len(name) > 23 else name, tiny, (20, 20, 20, 255), (255, 255, 255, 230))
    return img


def land(l):
    W, H = 1200, 800
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    g = hue_color(l["id"] + "-land", 0.45, 0.62, 60, 100)  # greens and olives
    far = tuple(min(255, int(c * 1.25)) for c in g)
    near = tuple(int(c * 0.78) for c in g)
    import math
    def hill(y0, amp, freq, phase, col):
        pts = [(x, y0 + amp * math.sin(x / W * math.pi * freq + phase)) for x in range(0, W + 1, 20)]
        d.polygon(pts + [(W, H), (0, H)], fill=col + (255,))
    hill(H * 0.40, 26, 2.2, zlib.crc32(l["id"].encode()) % 7, far)
    hill(H * 0.54, 18, 3.1, 1.3, g)
    hill(H * 0.72, 10, 1.7, 0.4, near)
    f, small, tiny = font(40), font(24), font(22)
    for n, s in enumerate(l["spots"], 1):
        x = s["x"] * W
        d.line((x, H * 0.44, x, H * 0.78), fill=(250, 250, 250, 255), width=6)
        d.line((x, H * 0.44, x, H * 0.78), fill=(40, 40, 40, 255), width=2)
        d.ellipse((x - 34, H * 0.42 - 34, x + 34, H * 0.42 + 34), fill=(255, 255, 255, 255), outline=(40, 40, 40, 255), width=4)
        centered(d, (x, H * 0.42), str(n), f, (40, 40, 40, 255))
        words = s["name"]
        # Two short lines at most.
        parts, line = [], ""
        for w in words.split():
            if len(line) + len(w) + 1 > 20 and line:
                parts.append(line); line = w
            else:
                line = (line + " " + w).strip()
        parts.append(line)
        for k, p in enumerate(parts[:3]):
            centered(d, (x, H * 0.82 + k * 28), p, tiny, (255, 255, 255, 255), (30, 30, 30, 255))
    centered(d, (W / 2, H * 0.96), "PLACEHOLDER: " + l["title"], small, (255, 255, 255, 255), (30, 30, 30, 255))
    return img


def main():
    force = "--force" in sys.argv
    animals = json.loads((ROOT / "data" / "animals.json").read_text(encoding="utf-8"))
    lands = json.loads((ROOT / "data" / "landscapes.json").read_text(encoding="utf-8"))
    SPRITES.mkdir(exist_ok=True)
    made_before = set(json.loads(MANIFEST.read_text())) if MANIFEST.exists() else set()
    wanted = {f"{a['id']}.webp": ("a", a) for a in animals}
    wanted.update({f"land-{l['id']}.webp": ("l", l) for l in lands})
    # Remove drawings for animals and landscapes that are no longer in the data.
    removed = []
    for f in SPRITES.glob("*.webp"):
        if f.name not in wanted:
            f.unlink(); removed.append(f.name)
    made, kept = [], []
    for name, (kind, item) in sorted(wanted.items()):
        path = SPRITES / name
        if path.exists() and not force and name not in made_before:
            kept.append(name)  # a real drawing: leave it alone
            continue
        (atlas(item) if kind == "a" else land(item)).save(path, "WEBP", quality=80, method=3)
        made.append(name)
    MANIFEST.write_text(json.dumps(sorted((made_before | set(made)) & set(wanted)), indent=1))
    print(f"Made {len(made)} placeholder files, kept {len(kept)} real drawings, removed {len(removed)} old files.")
    if removed:
        print("Removed: " + ", ".join(sorted(removed)))
    if kept:
        print("Kept (not placeholders): " + ", ".join(kept))


if __name__ == "__main__":
    main()
