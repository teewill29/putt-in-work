import json, base64, struct, sys
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.path import Path
from matplotlib.colors import LinearSegmentedColormap

course = json.load(open(sys.argv[1])); out = sys.argv[2]
real_par = [4,4,3,4,4,4,5,3,4,5,4,4,4,3,4,3,4,5]
stops = [(0, 0.10, 0.45, 0.75), (1, 0.15, 0.70, 0.45), (2, 0.85, 0.85, 0.20), (3, 0.98, 0.55, 0.12), (4.5, 0.90, 0.18, 0.15)]
cmap = LinearSegmentedColormap.from_list("s", [(p/4.5, (r, g, b)) for p, r, g, b in stops])
FT, IN = 3.28084, 39.3701

fig, axes = plt.subplots(6, 3, figsize=(15, 30), facecolor="#111")
for k, (h, ax) in enumerate(zip(course["holes"], axes.flat)):
    g = h["green"]; gr = g["grid"]
    cols, rows, cs = gr["cols"], gr["rows"], gr["cellSizeM"]
    ox, oy = gr["originM"]
    H = np.array(struct.unpack("<%df" % (cols * rows), base64.b64decode(gr["heightsM"])), dtype=float).reshape(rows, cols)
    gy, gx = np.gradient(H, cs)
    pct = np.hypot(gx, gy) * 100
    xs = ox + np.arange(cols) * cs; ys = oy + np.arange(rows) * cs
    X, Y = np.meshgrid(xs, ys)
    start = np.array([h["start"]["x"], h["start"]["y"]]); cup = np.array(g["cups"][h["cupIndex"]])
    u = (cup - start) / np.linalg.norm(cup - start); right = np.array([u[1], -u[0]])
    outline = np.array([[p[0], p[1]] if isinstance(p, list) else [p["x"], p["y"]] for p in g["outline"]])
    inside = Path(outline).contains_points(np.c_[X.ravel(), Y.ravel()]).reshape(X.shape)
    c = outline.mean(axis=0)
    sx = lambda x, y: (x - c[0]) * right[0] + (y - c[1]) * right[1]
    sy = lambda x, y: (x - c[0]) * u[0] + (y - c[1]) * u[1]
    SX, SY = sx(X, Y), sy(X, Y)
    ax.set_facecolor("#2c4a22")
    ax.pcolormesh(SX, SY, np.ma.masked_where(~inside, pct), cmap=cmap, vmin=0, vmax=4.5, shading="auto")
    Hin = np.ma.masked_where(~inside, (H - H[inside].min()) * IN)
    ax.contour(SX, SY, Hin, levels=np.arange(0, 40, 1.0), colors="white", linewidths=0.5, alpha=0.55)
    step = 8
    m = inside[::step, ::step]
    vx, vy = -gx[::step, ::step], -gy[::step, ::step]  # downhill
    ax.quiver(SX[::step, ::step][m], SY[::step, ::step][m], (vx * right[0] + vy * right[1])[m], (vx * u[0] + vy * u[1])[m],
              color="black", alpha=0.6, scale=0.9, width=0.004)
    ol = np.vstack([outline, outline[:1]])
    ax.plot(sx(ol[:, 0], ol[:, 1]), sy(ol[:, 0], ol[:, 1]), color="#cde8a0", lw=1.5)
    s2, c2 = (sx(*start), sy(*start)), (sx(*cup), sy(*cup))
    ax.plot([s2[0], c2[0]], [s2[1], c2[1]], ls="--", color="white", lw=1)
    ax.plot(*s2, "o", color="white", ms=8, mec="black")
    ax.plot(*c2, "o", color="black", ms=9, mec="white", mew=2)
    d = np.linalg.norm(cup - start) * FT
    # rise from the grid at start and cup (bilinear is close enough at this scale: nearest cell)
    def hat(p): return H[int(round((p[1] - oy) / cs)), int(round((p[0] - ox) / cs))]
    rise = (hat(cup) - hat(start)) * IN
    ax.set_title(f"{k+1}  ·  {d:.0f} ft  ·  {rise:+.1f} in  ·  par {h['par']}  (real {real_par[k]})",
                 color="white", fontsize=15, fontweight="bold")
    ax.set_xlim(-19, 19); ax.set_ylim(-19, 19); ax.set_aspect("equal"); ax.axis("off")
fig.suptitle("Texas Star · ball (white) at the bottom, cup at the top\ncolor = slope %, white lines = 1 in of height, arrows point downhill",
             color="white", fontsize=14, y=0.905)
sm = plt.cm.ScalarMappable(cmap=cmap, norm=plt.Normalize(0, 4.5))
cb = fig.colorbar(sm, ax=axes, orientation="horizontal", fraction=0.012, pad=0.01, aspect=60)
cb.set_label("slope %", color="white"); cb.ax.tick_params(colors="white")
fig.savefig(out, dpi=90, facecolor=fig.get_facecolor(), bbox_inches="tight")
print("ok")
