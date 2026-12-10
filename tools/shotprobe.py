"""Crop and describe a region of a screenshot: mean/sd per band, so 'nothing drawn' is measured."""
import sys
from PIL import Image

path, out = sys.argv[1], sys.argv[2]
box = tuple(int(v) for v in sys.argv[3:7]) if len(sys.argv) > 6 else None
im = Image.open(path).convert("RGB")
print("screen", im.size)
if box:
    im = im.crop(box)
im.save(out)
px = list(im.getdata())
n = len(px)
mean = tuple(sum(p[i] for p in px) / n for i in range(3))
var = tuple(sum((p[i] - mean[i]) ** 2 for p in px) / n for i in range(3))
print("crop", box, "->", im.size, "mean", tuple(round(m, 1) for m in mean),
      "sd", tuple(round(v ** 0.5, 1) for v in var))
# a few rows, left to right, to see whether anything is painted
w, h = im.size
for y in range(0, h, max(1, h // 12)):
    row = [im.getpixel((x, y)) for x in range(0, w, max(1, w // 10))]
    print("y=%3d" % y, " ".join("%02x%02x%02x" % p for p in row))
