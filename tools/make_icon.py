"""Render the FLEX Roblox app icon + launch mark natively (no SVG deps).

Roblox's own icon is a tilted rounded square with a square hole. We keep that read but
give it depth: dark radial bed, soft drop shadow, cool rim light and a white face with a
subtle vertical gradient. Run from the repo root:

    python tools/make_icon.py
"""
import math
import os

from PIL import Image, ImageDraw, ImageFilter

SIZE = 1024
TILT = 14.0           # degrees, same lean as the Roblox mark
FACE = 640            # outer square side (fills the tile: 62% of the canvas)
HOLE = 268            # inner cutout side
RADIUS_OUT = 96
RADIUS_IN = 40


def radial_bed(size=SIZE):
    """Dark bed with a light pool behind the mark, so the icon is not a flat black square."""
    small = 128
    img = Image.new("RGB", (small, small))
    px = img.load()
    cx = cy = small / 2
    for y in range(small):
        for x in range(small):
            d = math.hypot(x - cx, y - cy) / (small * 0.72)
            t = min(1.0, d)
            # center #1b2430 -> edge #05070a
            r = int(27 + (5 - 27) * t)
            g = int(36 + (7 - 36) * t)
            b = int(48 + (10 - 48) * t)
            px[x, y] = (r, g, b)
    return img.resize((size, size), Image.LANCZOS)


def rounded_mask(side, radius, tilt, size=SIZE):
    """Anti-aliased mask of a tilted rounded square, rendered 4x then downsampled."""
    scale = 4
    big = side * scale
    m = Image.new("L", (big, big), 0)
    d = ImageDraw.Draw(m)
    d.rounded_rectangle([0, 0, big - 1, big - 1], radius=radius * scale, fill=255)
    m = m.rotate(tilt, resample=Image.BICUBIC, expand=True)
    canvas = Image.new("L", (size * scale, size * scale), 0)
    canvas.paste(m, ((canvas.width - m.width) // 2, (canvas.height - m.height) // 2))
    return canvas.resize((size, size), Image.LANCZOS)


def vertical_face(size=SIZE, side=FACE, tilt=TILT):
    """White face with a faint top-to-bottom cool gradient."""
    scale = 4
    grad = Image.new("RGB", (1, side * scale))
    gp = grad.load()
    for y in range(side * scale):
        t = y / (side * scale - 1)
        gp[0, y] = (
            int(255 + (205 - 255) * t),
            int(255 + (214 - 255) * t),
            int(255 + (226 - 255) * t),
        )
    grad = grad.resize((side, side), Image.LANCZOS).convert("RGBA")
    grad = grad.rotate(tilt, resample=Image.BICUBIC, expand=True)
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    canvas.paste(grad, ((size - grad.width) // 2, (size - grad.height) // 2))
    return canvas


def build_icon(path):
    base = radial_bed().convert("RGBA")

    mask = rounded_mask(FACE, RADIUS_OUT, TILT)
    shadow = mask.filter(ImageFilter.GaussianBlur(26))
    shadow_layer = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    shadow_layer.paste(Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 150)), (0, 18), shadow)
    base = Image.alpha_composite(base, shadow_layer)

    face = vertical_face()
    base = Image.alpha_composite(base, Image.composite(face, Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0)), mask))

    hole_mask = rounded_mask(HOLE, RADIUS_IN, TILT)
    hole_img = Image.new("RGBA", (SIZE, SIZE), (9, 12, 17, 255))
    base = Image.alpha_composite(base, Image.composite(hole_img, Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0)), hole_mask))

    # A touch of blue light along the bottom edge, the accent the app uses everywhere.
    glow = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([SIZE * 0.12, SIZE * 0.72, SIZE * 0.88, SIZE * 1.08], fill=(0, 163, 255, 70))
    glow = glow.filter(ImageFilter.GaussianBlur(64))
    base = Image.alpha_composite(base, glow)

    base = base.convert("RGB")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    base.save(path, "PNG")
    print("wrote", path, base.size)


def build_mark(path, px=540):
    """The mark alone on transparent black — the launch screen and the SwiftUI splash."""
    canvas = Image.new("RGBA", (px, px), (0, 0, 0, 0))
    side = int(px * 0.62)
    mask = rounded_mask(side, int(side * 0.17), TILT, size=px)
    face = vertical_face(px, side, TILT)
    canvas = Image.alpha_composite(canvas, Image.composite(face, Image.new("RGBA", (px, px), (0, 0, 0, 0)), mask))
    hole = int(side * 0.42)
    hole_mask = rounded_mask(hole, int(hole * 0.17), TILT, size=px)
    # Launch bed is #0A0A0B, so the cutout matches it instead of pure black.
    hole_img = Image.new("RGBA", (px, px), (10, 10, 11, 255))
    canvas = Image.alpha_composite(canvas, Image.composite(hole_img, Image.new("RGBA", (px, px), (0, 0, 0, 0)), hole_mask))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    canvas.save(path, "PNG")
    print("wrote", path, canvas.size)


if __name__ == "__main__":
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    assets = os.path.join(here, "ios", "Sources", "Assets.xcassets")
    build_icon(os.path.join(assets, "AppIcon.appiconset", "icon-1024.png"))
    # 180 pt mark: one file per scale, so the launch screen stays sharp on every device.
    for scale, px in (("1x", 180), ("2x", 360), ("3x", 540)):
        build_mark(os.path.join(assets, "LaunchLogo.imageset", "launch-logo@%s.png" % scale), px)
