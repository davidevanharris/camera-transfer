"""Makes the small still pictures the Apple Watch app shows.

For each animal atlas WeatherFrog/Animals/<id>.webp (5 x 2 grid), cuts out cell 0 (the resting pose),
shrinks it to 192 x 192 and saves WatchApp/Animals/watch-<id>.png with a reduced palette, so the
watch never has to decode WebP and the app stays small. Also copies the app icon for the watch.

Run from weather-frog/:  python3 tools/make_watch_pictures.py
"""
import json
import os
import sys

from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "WeatherFrog", "Animals")
OUT = os.path.join(ROOT, "WatchApp", "Animals")
SIZE = 192


def main():
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(SRC, "animals.json"), encoding="utf-8") as f:
        animals = json.load(f)
    total = 0
    for animal in animals:
        aid = animal.get("id")
        path = os.path.join(SRC, f"{aid}.webp")
        if not aid or not os.path.exists(path):
            print(f"skip {aid}: no atlas", file=sys.stderr)
            continue
        atlas = Image.open(path).convert("RGBA")
        cell = atlas.width // 5
        still = atlas.crop((0, 0, cell, cell)).resize((SIZE, SIZE), Image.LANCZOS)
        small = still.quantize(colors=128, method=Image.Quantize.FASTOCTREE)
        target = os.path.join(OUT, f"watch-{aid}.png")
        small.save(target, optimize=True)
        total += os.path.getsize(target)
    print(f"{len(animals)} animals, {total // 1024} KB")

    icon = Image.open(os.path.join(ROOT, "WeatherFrog", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png"))
    icon.convert("RGB").save(os.path.join(ROOT, "WatchApp", "Assets.xcassets", "AppIcon.appiconset", "AppIcon-1024.png"), optimize=True)


if __name__ == "__main__":
    main()
