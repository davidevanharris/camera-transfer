"""Draws the Weather Frog app icons: an original, simple flat frog face on a sky-blue tile.
Run: python3 icons/make_icons.py  (needs Pillow). Writes icon-192.png, icon-512.png, icon-maskable-512.png."""
from pathlib import Path
from PIL import Image, ImageDraw

HERE = Path(__file__).parent
SKY_TOP, SKY_BOTTOM = (63, 153, 242), (158, 214, 250)
GREEN, DARK_GREEN, CHEEK = (92, 184, 92), (52, 128, 62), (255, 150, 140)

def draw(size, maskable):
    s = 4  # draw large, then shrink for smooth edges
    W = size * s
    img = Image.new("RGB", (W, W), SKY_TOP)
    d = ImageDraw.Draw(img)
    for y in range(W):  # vertical sky gradient
        t = y / W
        d.line([(0, y), (W, y)], fill=tuple(round(a + (b - a) * t) for a, b in zip(SKY_TOP, SKY_BOTTOM)))
    k = 0.78 if maskable else 1.0  # keep the face inside the maskable safe zone
    cx, cy = W / 2, W / 2 + W * 0.06 * k
    u = W * k
    def ell(x, y, rx, ry, **kw):
        d.ellipse([x - rx, y - ry, x + rx, y + ry], **kw)
    # Hill behind the face
    ell(cx, W + W * 0.25, W * 0.85, W * 0.5, fill=(104, 176, 108))
    # Head
    ell(cx, cy + u * 0.06, u * 0.36, u * 0.27, fill=GREEN)
    # Eye bumps
    for side in (-1, 1):
        ex = cx + side * u * 0.19
        ey = cy - u * 0.17
        ell(ex, ey, u * 0.13, u * 0.13, fill=GREEN)
        ell(ex, ey, u * 0.09, u * 0.09, fill=(255, 255, 255))
        ell(ex + side * u * 0.012, ey + u * 0.01, u * 0.045, u * 0.05, fill=(28, 36, 44))
        ell(ex + side * u * 0.025, ey - u * 0.015, u * 0.014, u * 0.014, fill=(255, 255, 255))
        ell(cx + side * u * 0.22, cy + u * 0.1, u * 0.05, u * 0.03, fill=CHEEK)
    # Smile
    w = max(2, round(u * 0.022))
    d.arc([cx - u * 0.17, cy - u * 0.04, cx + u * 0.17, cy + u * 0.17], start=20, end=160, fill=DARK_GREEN, width=w)
    # Nostrils
    for side in (-1, 1):
        ell(cx + side * u * 0.04, cy - u * 0.01, u * 0.012, u * 0.009, fill=DARK_GREEN)
    if not maskable:  # rounded tile for the plain icon
        mask = Image.new("L", (W, W), 0)
        ImageDraw.Draw(mask).rounded_rectangle([0, 0, W - 1, W - 1], radius=W * 0.22, fill=255)
        out = Image.new("RGBA", (W, W), (0, 0, 0, 0))
        out.paste(img, (0, 0), mask)
        img = out
    return img.resize((size, size), Image.LANCZOS)

if __name__ == "__main__":
    draw(192, False).save(HERE / "icon-192.png", optimize=True)
    draw(512, False).save(HERE / "icon-512.png", optimize=True)
    draw(512, True).save(HERE / "icon-maskable-512.png", optimize=True)
    print("icons written")
