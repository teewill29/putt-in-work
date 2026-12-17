# PHYSICS.md

All units SI. `PuttCore/Physics` is pure Swift (no UI imports) with unit tests against the analytic cases below.

## Constants

| Name | Value |
|---|---|
| Ball diameter | 0.04267 m (radius `R_b` = 0.021335 m) |
| Ball mass | 0.04593 kg |
| Cup diameter | 0.108 m (radius `R_c` = 0.054 m) |
| Gravity `g` | 9.81 m/s² |
| Stimpmeter release speed `v_s` | 1.83 m/s (6 ft/s) |

## 1. Rolling on a flat green

The ball decelerates at a constant rolling resistance `a_r`, set from green speed:

```
a_r = v_s² / (2 · S)        S = stimp reading in meters (stimp ft × 0.3048)
```

Stimp 10 gives `a_r` ≈ 0.549 m/s². On flat ground a putt launched at `v0` rolls `d = v0² / (2·a_r)`. A 20 ft putt on stimp 10 needs about 2.59 m/s.

**Skid:** a real putt skids before it rolls. v1 uses this effective rolling model because both the stimp reading and the carpet calibration measure a ball that also skidded, so the effect is mostly built in. Leave a seam for an explicit skid phase (sliding friction until `v = ω·R_b`) as a later refinement, turned on only if validation shows a bias. **Measured (Dec 16 2026, owner's mat):** the camera sees the skid clearly: about 3 m/s² for 0.12–0.25 s, rolling at about 5/7 of launch speed on firm putts, then ≈ 0.23 m/s². The tracker now reports the true launch speed (TRACKING.md §7). For distance the tracker reports a **roll-out speed** (the roll traced back to the address), so the skid is out of the picture: rest distance = v_rollout² / (2·a_roll). Build 31 tape readings: a_roll = 0.251 m/s² (stimp-equivalent ≈ 22 ft) at 8 % RMS, better modeled as 0.145 + 0.225·v (3.7 % RMS); see TRACKING.md §7.

## 2. Slopes

The green is a height map `h(x, y)`. For a rolling ball (solid sphere, moment of inertia 2/5·m·R²), gravity along the slope is scaled by 5/7:

```
a = −a_r · v̂  −  (5/7) · g · ∇h(x, y)
```

`v̂` is the unit velocity. Small-angle form is fine for green slopes (under 10%).

**Integration:** semi-implicit Euler at dt = 1 ms, or RK4 at 2 ms. If friction would flip the velocity's sign within a step, clamp speed to zero for that step.

**Stopping:** when speed < 0.005 m/s, the ball stops if `(5/7)·g·|∇h| ≤ a_r`. Otherwise it keeps rolling downhill from rest.

**Height sampling:** use bicubic (Catmull-Rom) interpolation so the slope is smooth. Bilinear gives a kinked gradient at cell edges, and you'll see that as wobbly break.

## 3. Cup capture

Each step, check whether the ball's center is inside the cup circle.

- While the center is over the hole, the ball is falling: no friction or slope force, it moves in a straight line.
- Track time spent over the hole. The ball is **holed** if it stays over the hole for at least `t_drop = sqrt(2·R_b / g)` ≈ 0.066 s, which means it has dropped about a ball radius before reaching the far edge. It's also holed if it stops over the hole.
- Otherwise it **lips out** and continues with its velocity (v1). Lip-out deflection is a later refinement.
- **Lip-outs (owner, Dec 17 2026; replaces the line above):** a firm putt that crossed the edge rolled straight on at full speed. Now:
  - *How far it drops:* the ball's center sinks ½·g·t² while over the hole, but while it's less than a ball radius inside the rim it rests on the rim edge and can sink no lower than R_b − √(R_b² − s²) (s = how far inside the rim it got). Holed once it has dropped a ball radius, or if it stops over the hole.
  - *At the far rim:* it must climb back out of that depth with its speed away from the cup (v_n, along the rim's normal there), pivoting on the edge: ½·(7/5)·v_n² > g·drop. If not, it falls back in (holed).
  - *If it climbs out:* it leaves with √(v_n² − (10/7)·g·drop) × 0.7 outward and its speed along the rim × 0.9 (`RollSimulator.rimOutwardKeep`, `rimAlongKeep`; estimates, to tune against real lip-outs). Losing most of v_n turns it around the cup, so it spins out slower and in a new direction, and in cup pong can drop in the next cup.
  - Capture speed vs. how far off center the ball catches the cup (tests `CupCaptureTests`): 1.62 m/s dead center, 1.51 at 2 cm, 0.40 at 4 cm, 0.19 at 5 cm (the edge). A lip-out at 1.2 m/s, 4 cm off center, leaves turned 8.6° round the cup.
- **Built** in `RollSimulator` (Dec 2026, for the Phase 1 distance drill): `simulate(…, cup:)` returns `.holed`. Tests: center at 1.5 m/s drops, 1.8 lips out, a center 1 mm outside the cup never drops, 1 cm inside the edge drops at 0.3 m/s and lips out at 1.2.

Check: a dead-center putt crosses 0.108 m of hole, so the maximum make speed is 0.108 / 0.066 ≈ 1.64 m/s. Off-center putts cross a shorter chord and have a lower limit. That matches the well-known result that firm putts only drop near the center.

## 4. Off the green

- The green has an outline polygon. Outside it is fringe with `a_r × 3` (tunable).
- If the ball ends up past the fringe (more than 0.9 m outside the outline, the collar drawn on the TV) it's in the rough and out of bounds: 1-stroke penalty and replay from where it was hit, like OB off a tee (owner, after build 47; was 1.5 m and back to the edge).

## 5. Carpet calibration (validation mode)

From the golfer's calibration putts we have launch speeds `v_i` from the tracker and real stop distances `d_i` from a tape measure. The model is `d = k · v²` with `k = 1 / (2·a_carpet)`. Least squares through the origin:

```
k = Σ(d_i · v_i²) / Σ(v_i⁴)        a_carpet = 1 / (2k)
```

Validation putts compare predicted `v²·k` against real distance. Report median and worst % error, mean signed error (consistent long/short means a speed or scale bias, and a 1% scale error shows up as about 2% distance error), and scatter.

The fitted `a_carpet` also feeds the tracker's trajectory fit (`TRACKING.md` section 7).

## 6. Walls (mini golf)

- Walls are line segments. Bumpers are circles.
- Collision: sweep the ball circle against segments each step (continuous collision, no tunneling at high speed).
- On impact: normal velocity reverses × restitution `e` = 0.75. Tangential velocity × 0.95. Both tunable per wall.
- Ramps and hills use the same height map physics as greens.
- Moving obstacles later: kinematic segments with known velocity, collisions in their frame.

## 7. Green file format

```json
{
  "version": 1,
  "name": "Hole 7 - Back Tier",
  "seed": 48213,
  "stimp": 10.5,
  "outline": [[0, 0], [24.1, 1.2], "...polygon in meters..."],
  "grid": {
    "originM": [-2, -2],
    "cellSizeM": 0.1,
    "cols": 300,
    "rows": 260,
    "heightsM": "base64 Float32Array, row-major"
  },
  "cups": [[14.2, 9.8], [6.1, 17.3]],
  "fringeMultiplier": 3.0
}
```

A course:

```json
{
  "version": 1,
  "name": "Carpet Classic",
  "holes": [
    { "green": "greens/07-back-tier.json", "cup": 0, "startBandFt": [8, 45], "par": 2 }
  ]
}
```

Greens can be inline or referenced by path. Also accept a grayscale PNG height map with `minHeightM` / `maxHeightM`, so greens can be made in any image editor.

A mini golf hole adds `walls: [[x1, y1, x2, y2], ...]`, `bumpers: [[x, y, r, e], ...]`, `tee: [x, y]` and an optional height map.

## 8. Procedural green generator

Seeded, so a seed reproduces the green.

- **Shape:** 450–650 m² (about 5,000–7,000 sq ft). Superellipse with low-frequency noise on the radius.
- **Height:** a base tilt (1–2.5%), plus 2–5 Gaussian mounds or hollows (amplitude 5–25 cm, sigma 2–6 m), plus an optional tier (a 15–40 cm rise blended over 1.5–3 m with smoothstep).
- **Limits:** slope under 5% anywhere on the green. Cup spots only where slope is under 3% within 1 m of the cup. Reject and re-roll greens that break the limits.
- **Start spots:** random points inside the outline, within the hole's distance band from the cup, at least 0.5 m from the edge.

## 9. Required tests

- Flat: simulated distance matches `v0²/(2·a_r)` within 0.5% for speeds 0.3–4 m/s.
- Uniform slope, straight uphill/downhill: matches `v0² / (2·(a_r ± (5/7)·g·slope))` within 0.5%.
- Side slope: the ball breaks downhill, and the break grows as the ball slows.
- Stop rule: a ball at rest on 2% slope at stimp 10 stays put. On 9% it rolls.
- Cup: center putt at 1.5 m/s drops, at 1.8 m/s lips out. A putt whose center misses the cup circle never drops.
- Walls: a head-on hit returns at `e × speed`. A 45° hit reflects at 45°. No tunneling at 5 m/s.
- Carpet fit: recovers a known `a_carpet` from synthetic putts with noise.
