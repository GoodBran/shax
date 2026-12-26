#!/usr/bin/env python3
"""Turn the app's own exports into images for the site and film.

Export them first (see Packaging/README.md), then run: python3 site/art.py
"""
import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / ".build/site-art"
READY = SOURCE / "ready"
OUT = ROOT / "site/public/images"
# The export runs in the background, where macOS turns the window buttons gray.
BUTTONS = [(52, "#ff5f57"), (98, "#febc2e"), (144, "#28c840")]


def color_buttons(image):
    big = Image.new("RGBA", (200 * 4, 104 * 4))
    draw = ImageDraw.Draw(big)
    for x, color in BUTTONS:
        draw.ellipse([(x - 14.5) * 4, (52 - 14.5) * 4, (x + 14.5) * 4, (52 + 14.5) * 4], fill=color)
    image.alpha_composite(big.resize((200, 104), Image.LANCZOS))


READY.mkdir(exist_ok=True)
for path in sorted(SOURCE.glob("*.png")):
    image = Image.open(path).convert("RGBA")
    if image.width == 1388:
        color_buttons(image)
    image.save(READY / path.name)


def web(name, target, width=None, quality=84):
    for suffix, end in (("", ""), ("Dark", "-dark")):
        image = Image.open(READY / f"{name}{suffix}.png")
        if width:
            image = image.resize((width, round(image.height * width / image.width)), Image.LANCZOS)
        image.save(OUT / f"{target}{end}.webp", quality=quality, method=6)


for name in ("Connection", "Rules"):
    web(name, name.lower())
for name, target in (("Panel", "panel"), ("PanelReady", "panel-off"), ("PanelLost", "panel-lost")):
    web(name, target)
for code in ("JP", "SG", "HK", "US", "GB", "DE"):
    web(f"Map-{code}", f"map-{code.lower()}", 1920, 72)
