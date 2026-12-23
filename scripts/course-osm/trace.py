"""Trace a green (light green line) and its bunkers (pale tan lines) from a planning-app screenshot.
Usage: trace.py IN.png OUT_PREFIX  -> OUT_PREFIX.json (pixel polygons) and OUT_PREFIX_overlay.png"""
import sys, json
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

src, out = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGB"); im = np.array(img).astype(int)
R, G, B = im[..., 0], im[..., 1], im[..., 2]
H, W = R.shape
yy, xx = np.mgrid[0:H, 0:W]
map_area = (yy > int(H * 0.175)) & (yy < int(H * 0.735))   # between the title bar and the map's credits
green_line = map_area & (G > 180) & (G - R > 50) & (G - B > 30)
bunker_line = map_area & (R > 190) & (R - B > 40) & (R - B < 105) & (B > 110) & (R - G < 35)

# The planning app's own marks (pin ring, shot circles, red trouble dots, the white shot line) can
# sit on an outline: they bridge the gap so the outline still closes.
marks = map_area & (((R > 200) & (G > 140) & (G < 220) & (B < 110))      # yellow / orange rings
                    | ((R > 190) & (G < 90) & (B < 90))                   # red dots
                    | ((R > 235) & (G > 235) & (B > 235))                 # white line, circles
                    | ((R < 35) & (G < 35) & (B < 35)))                   # black number circles

def regions(line, min_area):
    near = ndimage.binary_dilation(line, iterations=25)
    line = line | (marks & near)
    closed = ndimage.binary_closing(ndimage.binary_dilation(line, iterations=3), iterations=6)
    filled = ndimage.binary_fill_holes(closed)
    inside = filled & ~closed                          # the hole inside each closed outline
    lab, n = ndimage.label(inside)
    polys = []
    for k in range(1, n + 1):
        m = lab == k
        if m.sum() < min_area: continue
        m = ndimage.binary_dilation(m, iterations=4)     # back out to the line's middle
        cs = plt.contour(m.astype(float), levels=[0.5]); plt.close("all")
        segs = max(cs.allsegs[0], key=len)
        polys.append([(float(x), float(y)) for x, y in segs[::3]])
    return polys

greens = regions(green_line, 20000)
bunkers = regions(bunker_line, 1500)
green = max(greens, key=len) if greens else []
json.dump({"size": [W, H], "green": green, "bunkers": bunkers}, open(out + ".json", "w"))
ov = img.copy(); d = ImageDraw.Draw(ov)
if green: d.line(green + [green[0]], fill=(255, 0, 255), width=5)
for b in bunkers: d.line(b + [b[0]], fill=(0, 255, 255), width=5)
y0, y1 = int(H * 0.175), int(H * 0.735)
ov.crop((0, y0, W, y1)).resize((W // 2, (y1 - y0) // 2)).save(out + "_overlay.png")
print(f"green {len(green)} pts, bunkers {len(bunkers)}")
