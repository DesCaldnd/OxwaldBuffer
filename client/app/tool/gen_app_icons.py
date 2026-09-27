#!/usr/bin/env python3
"""Generates all platform app icons from the repo's assets/icon.jpg.

The source is a rounded "tile" on a dark background with a drop shadow. We cut
the tile out (transparent outside its rounded corners), and for Android's
adaptive icon / iOS we also extract the glyph (phone + laptop + lock) from the
tile's gradient so it can be placed on a clean full-bleed background.

    python3 client/app/tool/gen_app_icons.py      (requires Pillow)
"""
import json
import os

from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
APP = os.path.join(ROOT, "client", "app")
SRC = os.path.join(ROOT, "assets", "icon.jpg")

# Tile geometry in the 1024x1024 source (measured: edges at 167..856, the
# corner curve meets the diagonal 42 px in => radius ~= 42 / (1 - 1/sqrt2)).
TILE_BOX = (167, 167, 857, 857)
TILE_RADIUS = 143
SS = 4  # supersampling for smooth mask edges


def rounded_mask(size, radius, inset=1):
    big = Image.new("L", (size * SS, size * SS), 0)
    ImageDraw.Draw(big).rounded_rectangle(
        (inset * SS, inset * SS, (size - inset) * SS - 1, (size - inset) * SS - 1),
        radius=radius * SS, fill=255)
    return big.resize((size, size), Image.LANCZOS)


def tile_rgba():
    src = Image.open(SRC).convert("RGB")
    tile = src.crop(TILE_BOX)
    out = tile.convert("RGBA")
    out.putalpha(rounded_mask(tile.width, TILE_RADIUS))
    return out.resize((1024, 1024), Image.LANCZOS)


def glyph_rgba():
    """Glyph with alpha, separated from the tile's vertical gradient."""
    src = Image.open(SRC).convert("RGB")
    tile = src.crop(TILE_BOX)
    w, h = tile.size
    px = tile.load()
    # Background per row: sampled left of the phone and right of the laptop,
    # inside the tile border.
    bg_rows = []
    for y in range(h):
        samples = [px[x, y] for x in (40, 50, 60, w - 60, w - 50, w - 40)]
        bg_rows.append(tuple(sorted(c[i] for c in samples)[len(samples) // 2] for i in range(3)))
    out = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    op = out.load()
    x0, x1, y0, y1 = 70, w - 70, 90, h - 90  # skip the tile's own outline
    for y in range(y0, y1):
        bg = bg_rows[y]
        bl = sum(bg) / 3
        for x in range(x0, x1):
            p = px[x, y]
            lum = sum(p) / 3
            a = max(0.0, min(1.0, (lum - bl - 28) / 90))
            if a <= 0:
                continue
            col = tuple(max(0, min(255, int((p[i] - (1 - a) * bg[i]) / a))) for i in range(3))
            op[x, y] = col + (int(a * 255),)
    bbox = out.getbbox()
    return out.crop(bbox)


def gradient_bg(size):
    """Full-bleed background matching the tile: blue glow at top, dark bottom."""
    top, bottom = (16, 64, 130), (17, 22, 38)
    img = Image.new("RGB", (size, size))
    d = ImageDraw.Draw(img)
    for y in range(size):
        t = (y / (size - 1)) ** 0.8
        d.line([(0, y), (size, y)], fill=tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3)))
    return img


def fit_center(img, canvas, box_frac, bg=None):
    """Scale img to fit box_frac of the canvas side, centered."""
    c = bg.copy().convert("RGBA") if bg is not None else Image.new("RGBA", (canvas, canvas), (0, 0, 0, 0))
    target = int(canvas * box_frac)
    scale = target / max(img.size)
    g = img.resize((max(1, int(img.width * scale)), max(1, int(img.height * scale))), Image.LANCZOS)
    c.alpha_composite(g, ((canvas - g.width) // 2, (canvas - g.height) // 2))
    return c


def save(img, path, size):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.resize((size, size), Image.LANCZOS).save(path)


def main():
    tile = tile_rgba()
    glyph = glyph_rgba()
    os.makedirs(os.path.join(APP, "assets", "icon"), exist_ok=True)
    tile.save(os.path.join(APP, "assets", "icon", "app_icon.png"))

    # macOS: Big Sur grid — 824 px tile in a 1024 canvas.
    mac = fit_center(tile, 1024, 824 / 1024)
    macdir = os.path.join(APP, "macos", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    for s in (16, 32, 64, 128, 256, 512, 1024):
        save(mac, os.path.join(macdir, f"app_icon_{s}.png"), s)

    # Windows: full tile, multi-size ICO.
    tile.save(os.path.join(APP, "windows", "runner", "resources", "app_icon.ico"),
              sizes=[(s, s) for s in (16, 20, 24, 32, 40, 48, 64, 128, 256)])

    # Linux: plain PNG (used by the .desktop file / window icon if wired).
    save(tile, os.path.join(APP, "linux", "runner", "resources", "app_icon.png"), 512)

    # iOS: no transparency allowed — glyph on the full-bleed gradient.
    ios = fit_center(glyph, 1024, 0.74, gradient_bg(1024)).convert("RGB")
    iosdir = os.path.join(APP, "ios", "Runner", "Assets.xcassets", "AppIcon.appiconset")
    for item in json.load(open(os.path.join(iosdir, "Contents.json")))["images"]:
        pt = float(item["size"].split("x")[0])
        px = int(round(pt * int(item["scale"][0])))
        ios.resize((px, px), Image.LANCZOS).save(os.path.join(iosdir, item["filename"]))

    # Android legacy (pre-8.0): rounded tile with a small margin.
    res = os.path.join(APP, "android", "app", "src", "main", "res")
    legacy = fit_center(tile, 1024, 0.92)
    dens = {"mdpi": 1, "hdpi": 1.5, "xhdpi": 2, "xxhdpi": 3, "xxxhdpi": 4}
    for name, k in dens.items():
        save(legacy, os.path.join(res, f"mipmap-{name}", "ic_launcher.png"), int(48 * k))
        # Adaptive layers are 108 dp; the glyph must stay inside the 66 dp safe zone.
        n = int(108 * k)
        fg = fit_center(glyph, n, 52 / 108)  # diagonal stays inside the 72 dp visible circle
        fg.save(os.path.join(res, f"mipmap-{name}", "ic_launcher_foreground.png"))
        gradient_bg(n).save(os.path.join(res, f"mipmap-{name}", "ic_launcher_background.png"))
        mono = Image.new("RGBA", fg.size, (255, 255, 255, 0))
        mono.putalpha(fg.getchannel("A"))
        mono.save(os.path.join(res, f"mipmap-{name}", "ic_launcher_monochrome.png"))
    anydpi = os.path.join(res, "mipmap-anydpi-v26")
    os.makedirs(anydpi, exist_ok=True)
    with open(os.path.join(anydpi, "ic_launcher.xml"), "w") as f:
        f.write('<?xml version="1.0" encoding="utf-8"?>\n'
                '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
                '    <background android:drawable="@mipmap/ic_launcher_background"/>\n'
                '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
                '    <monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>\n'
                '</adaptive-icon>\n')
    print("icons generated")


if __name__ == "__main__":
    main()
