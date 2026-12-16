# TRACKING.md

How the camera turns a putt into numbers. Accuracy targets are in `SPEC.md`: start direction ±0.5°, ball speed ±3%.

## 1. Camera setup

- Camera points straight down, 3–4 ft above the surface. At that height a wide phone or action-camera lens covers several feet, and at 1080p the ball is roughly 50–70 px across. That's plenty.
- **Measured (Dec 2026):** the iPhone 15 Continuity Camera at 1920×1080 calibrated twice to fx ≈ 2500 px (2518 from 5 views, 2500 from 15 tilt-checked views): only about 42° across, much narrower than expected. The view on the mat is about 0.77 × camera height wide and 0.43 × height deep: at 3.5 ft, about 2.7 × 1.5 ft, with the ball about 100 px across. That fits the Phase 1 ball zone (4 in behind to 24 in in front) with little margin and is too tight for putter backswing tracking later. At about 5 ft it's 3.8 × 2.2 ft with the ball about 70 px. The lens calibration doesn't change with height. Any zoom or framing setting on the Continuity Camera must stay fixed: it changes the lens.
- **Owner's setup (Dec 14 2026):** iPhone pointing straight down from a desk-clamp arm that reaches out over a black velvet putting mat (11 in × 111.8 in, two parallel printed white lines with foot marks at 2–9 ft). Lens as high as the arm allows, about 48–57 in above the floor. Update Dec 16 2026: the ball starts on the 2 ft mark, between the lines (room layout). At 57 in, centered over the 3½ ft mark, the view is about 44 × 24 in (mat 1.7–5.3 ft) and holds the 3, 4 and 5 ft marks; at 48 in, center over the 3 ft mark (3 and 4 ft marks in view). Same geometry as before shifted 1 ft: the ball is 1 ft behind the first reference mark. About 7 ft 4 in of mat past the ball for measured finishes. Diagram: `calibration/putting-mat-setup.png`. The mat runs parallel to the desk edge; the desk must stay out of the picture. Earlier side-view and MLM-holder setups are dropped.
- Tracking zone: from about 4 in behind the ball to 24 in in front of it, plus some width for putter tracking.
- The camera must not move during a session. If marker positions drift by more than 2 px between frames, warn and pause.
- **Orientation (rolling shutter):** mount the camera so the target line runs along the image's long (horizontal) axis. See section 4.
- **Camera checks before calibrating:** stabilization and automatic reframing (Center Stage) must be off. Either warps each frame differently and no lens calibration can undo that. The iPhone (Continuity Camera) is the current camera; it needs its own lens calibration and readout-time measurement.

## 2. Lens calibration (once per camera + resolution + lens mode)

Wide lenses are distorted. Without correction, straight lines bend and measured speed and direction drift across the frame.

**Procedure (owner does this once, no printer needed):**
1. Mount the camera exactly as for putting (iPhone 15 via Continuity Camera, landscape, Center Stage off), TV connected.
2. The checkerboard (9×6 inner corners, 10×7 squares, white margin) goes on a **tablet** (default: `calibration/checkerboard-9x6-4x3.png` or `-16x10.png` from the build download, opened full screen, brightness up, auto-rotate off) or on the **MacBook's own screen** (only if the laptop can reach the mat while still driving the TV).
3. Control window › **Lens calibration** › pick the camera and where the board is › **Start lens calibration**. The camera feed, detected corners and a coverage grid fill the TV.
4. **Easiest: move the camera, not the board.** Lay the tablet flat on the mat, take the iPhone off the mount (wireless Continuity Camera works at 60 fps) and hold it about a foot above the tablet, in the same landscape orientation it's mounted in (same edge up, or the image flips and the calibration doesn't apply). Tilt and move the phone so the board lands in every edge and corner of the picture, holding still for each click. The lens doesn't care which of the two moves. Then remount the phone the same way up.
   Alternatively, hold the board close enough to the camera that it's detected (a tablet: about 1–2 ft from the camera; a foot above the mat is too small, about 13 px squares), and move and tilt it so the whole board reaches every edge and corner of the picture. Distance doesn't matter to the lens fit; any focus-related scale change is absorbed by the per-session marker pose. Hold still for each view until the click. Red grid cells still need views.
5. Press Return (or the clicker) once the TV says ready: ≥ 15 views, ≥ 85 % coverage, and ≥ 3 tilted views about each axis (one edge of the board ≥ 5 % longer than the opposite edge; tip it about 30°). Return is refused before that. 40 views max. Esc cancels, R starts over.

**Why the tilt requirement:** views that all face the camera squarely don't determine the focal length (it trades off against distance). In `calib_smoke`, 5 flat views fit to 0.18 px with fx = 8918 px against a true 950, and OpenCV's own fx standard deviation (0.05 %) didn't flag it. Adding 3 views per axis that just pass the tilt cue gave fx = 950.9. A saved calibration with fewer than 12 views (after outlier drops) is marked not usable.

A screen is flatter than a taped print. Square size only affects each view's board pose, not the lens, so it needn't be known: the Mac screen's comes from its reported size, a tablet's is recorded as a nominal 20 mm.

**Calibration requirements (in-app, OpenCV via the bridge):**
- Live: a quick half-resolution detector tracks the board; a view is taken only after the board has been still (mean corner speed ≤ 12 px/s, or ≤ 1.5 px between detections) for 0.25 s and differs from every view already taken (or reaches a new coverage cell). Taken views are re-detected at full resolution with sub-pixel accuracy (`findChessboardCornersSB`).
- Standard model for the iPhone; `cv::fisheye` only for very wide (action-camera) lenses (a toggle).
- Outliers: while some view's error is over 3× the median (and over 0.5 px), the worst one is dropped and the fit redone, up to 20 % of the views.
- Standard model: k3 is held at 0 unless the image reaches a normalized radius of 0.6 (a wide view). For a narrow view k2 and k3 overfit together: the owner's first real iPhone fit (fx ≈ 2500, corner radius 0.44) gave k2 = 0.89, k3 = −5.5, cancelling mid-frame and about 7 px wrong at the frame corners. With k3 fixed, the same views agree with simpler models (≈ 7–10 px corner correction).
- Near-duplicate views are rejected even when they add needed tilt.
- Saved calibrations keep their views and a `fitVersion`; when the fitting rules improve, the app re-fits them automatically instead of asking for a new calibration.
- Output `{ model, width, height, K, D, rmsPx, perViewRmsPx, coverage, views }` as JSON in `~/Library/Application Support/Putt In Work/`, one file per camera + resolution. Target `rmsPx < 0.5`. Warn above 1.0; above that the result is refused.
- Focus is locked during calibration if the camera allows it (focus changes the lens slightly). The Continuity Camera may not allow it; the result says which.
- Distortion is only known where the board went: the coverage grid matters as much as the error.
- Linux accuracy test (`Bridge/LinuxSmoke/calib_smoke.cpp`): boards rendered through known lenses must be recovered to within 0.3 px (standard lens) of the true lens after the per-session marker homography, everywhere the board was seen.

The app undistorts **points** (marker corners, ball centers), not whole frames. That's cheaper and more precise.

## 3. Mat markers and pose (set up once, checked every session)

**Current method on the owner's mat: its own printed marks** (built Dec 14 2026).
- Reference points: where each printed foot mark crosses each of the two printed lines (a "+"). With three marks in view that is 6 points; with two, 4. On the owner's mat: the 3, 4 and 5 ft marks (ball on the 2 ft mark). The simulations below used the 2–4 ft marks with the ball at 1 ft: the same geometry.
- Measured with a ruler, to 1/16 in: the line spacing (center to center) and, along one line, mark 1 → mark 2 and mark 1 → mark 3. `MarkerLayout.printedMat` takes the crossings as an exact rectangle grid (the marks are printed square across the lines). Measuring each line's marks separately would let tape slop skew the grid: in simulation that turned the reference by up to about 0.2° (1 σ) on lines about 2 in apart.
- Clicks: top line marks 1, 2, 3, then bottom line marks 1, 2, 3 (mark 1 = nearest the ball). The mat file records `markerStyle = printedMat` so Check mat uses the same finder settings and labels.
- Finder: `TapeCrossFinder` with `Config.printedMat` (small blobs, 3 px arm-end margin, 1 px sample step): the long line is the first strip, the tick the second. `PrintedMarkFinderTests` (rendered 2–3 mm lines with ±0.5 in ticks and the printed foot numbers, overhead 57 in, lens distortion): every crossing within 0.02 px.
- `PrintedMatTests` (overhead, 3° off vertical, 0.3 px point noise, ±1/32 in tape slop, 0.2 px ball noise, 30 fps): 57 in up with the 2–4 ft marks, lines 2.2 in apart: start direction −0.02° ± 0.08°, speed −0.1% ± 0.5%. 48 in up with the 2–3 ft marks: 0.02° ± 0.11°, 0.1% ± 0.7%. At 1 px point noise direction degrades to about ± 0.29°, so the finder must stay sub-pixel.
- Print accuracy is not trusted; the owner measures. Still to confirm on the real mat: the finder on real printing (fuzzy edges on velvet).
- The printed lines run beside the ball (see section 5).

**Current method: tape crosses** (the owner has no printer; ArUco markers can replace them later behind the same `MatCalibration`). Stays as the fallback.
- 5 crosses of light tape on a dark, taut, taped-down blanket (`calibration/tape-cross-setup.png`): A and B on the far side with A → B the putting direction, C and D on the near side, E between A and B. All inside the camera view, out of the ball path and putter swing.
- **Measuring:** all 10 center-to-center distances to 1/16 in, typed into the control window (`MeasuredLength` parses 38 1/16, 38-1/16, 38.0625, feet-inches, cm, mm). `MarkerLayoutSolver` lays the crosses out by least squares (A at the origin, B on +x).
- **Consistency, two independent checks:**
  1. Leave-one-out: each distance against what the other nine imply, divided by its expected spread for honest readings (1/32 in per reading, propagated through the geometry). Above 4 spreads the layout is refused and the worst pair is named. Some pairs (E on the A–B line) can't be pinned down by the others, so this alone misses some 1/4 in misreads.
  2. The image: the 5 crosses must fit one plane mapping (8 parameters from 10 numbers). Honest readings fit within about 0.25 px; every 1/4 in misread in the synthetic tests pushes the fit past 0.6 px ("fair") and is flagged. Tested in `MatSetupTests.testEveryQuarterInchMisreadIsCaught`.
- **Clicking:** the golfer clicks each cross once (A–E). `TapeCrossFinder` finds the tape blob near the click (Otsu threshold, nearest component), the two strip directions (sharpest perpendicular projection), then fits each strip's center line from the half-level crossings of both tape edges along all four arms, away from the overlap, and intersects the lines. Averaged over 6 frames. Synthetic accuracy: < 0.15 px with noise, blur, lens distortion and tilt. A T or L shape is refused.
- **Every session:** "Check mat" re-finds the crosses near their saved pixels. Within 1 px: unchanged. Moved more, but still fitting the measured layout: the camera moved, the pose is re-fitted and saved. Not fitting: the blanket or tape moved, set up again.
- **Camera angle:** overhead is not required. `ViewAngleTests` (synthetic putts, 0.2 px ball noise, tape slop, real cross finder): overhead 5 ft 0.03° ± 0.04° start direction; side view 45° from 3 ft up −0.08° ± 0.07°; 25° from 1.5 ft up with 6 in crosses −0.04° ± 0.09°. Speed within 0.1% in all. At 15° and below the far crosses get too thin for the finder; with perfect crosses 8° (6 in up) gives −0.26° ± 0.17°, borderline for the ±0.5° target. Put the camera across the line from the golfer, at least about 1.5 ft up.
- Strip center lines are fitted after removing lens distortion, dropping samples where the strip narrows (slanted arm ends seen at an angle) and outliers.
- Center Stage is forced off whenever the camera opens (it would pan and zoom the picture).

**Pose:**
1. Find the cross centers. Undistort them with the lens calibration.
2. Fit a homography from mat-plane coordinates to normalized image coordinates.
3. Decompose with K to get camera rotation and translation (Zhang's method: `[r1 r2 t] = λ K⁻¹ H`, `r3 = r1 × r2`, re-orthonormalize with SVD).
4. Show reprojection error in the test screen. Target < 1 px.

**Parallax correction (required):** the ball's center sits 21.3 mm above the mat. Mapping ball pixels onto the mat plane makes every distance about `h / H` too large, roughly 2% at 1 m camera height, which is a 2% speed bias. Instead, intersect each ball-center ray with the plane `z = 0.021335 m`.

## 4. Frame timestamps

- **Recorded file:** `AVAssetReader` with `AVAssetReaderTrackOutput`, reading every frame (no playback, no drops). Timestamp = each sample buffer's presentation time. Don't trust the nominal fps. Read it from the frames.
- **Live:** `AVCaptureVideoDataOutput`. List the device's formats, pick the highest frame rate at ≥ 1080p, and lock `activeVideoMinFrameDuration`/`activeVideoMaxFrameDuration` to it. Timestamp = the sample buffer's presentation time (host clock). Count drops via `captureOutput(_:didDrop:from:)`. Set `alwaysDiscardsLateVideoFrames = false` while a shot is being tracked.
- Show what the camera actually delivers in the test screen: format, fps, dropped frames.
- **Rolling shutter.** Phones, action cameras and most webcams read the sensor row by row over a readout time `τ` (often 5–20 ms). A point in image row `y` was captured at `t_frame + (y / H) · τ` (`H` = image height in rows; sign depends on readout direction). The ball's path is unaffected (each center is a real position), but its timestamps are skewed. Motion along the readout direction scales measured speed by about `1 ± v·τ / H_m` (`H_m` = frame height on the mat): at 2.5 m/s, τ = 15 ms, H_m = 1 m that is ~4%, more than the whole speed budget. Motion across rows is nearly unaffected (~0.3% at a 5° start line). So:
  1. Mount the camera with the target line along image rows (section 1).
  2. The tracker timestamps each ball center with its row: `t = t_frame + (y / H) · τ`.
  3. Measure `τ` per camera mode, stored with the lens calibration: film a mains-powered LED or fluorescent light up close (it flickers at 120 Hz in the US). With a fast shutter, the frame shows horizontal bands; `τ = H · (1/120) / rowsPerBandPeriod`. Until `τ` is measured, assume 0 and keep the orientation rule.
- **Timing check (test screen):** film a phone showing a millisecond stopwatch for 10 s. The app's timestamps must agree with the stopwatch within 1%.

## 5. Ball detection

`BallTracker` (built Dec 14 2026). Runs on the vision queue on the tracking zone only: the reference marks' box on the mat, widened 0.5 m behind, 0.35 m ahead and 9 cm to each side, clipped to the picture. Luma plane only.

1. **Background:** the mean of the first 10 frames. Round ball-sized bright blobs in it (a ball already lying there) are painted out with the mat level. Updated every 4th frame (5% per update) where the frame is within 2× the threshold of it and away from the ball; never while tracking. If more than a quarter of the zone differs for over a second (lights, auto exposure), the background is relearned.
2. **Candidates:** frame minus background over 2×2 blocks, threshold 28 luma levels per pixel (bright only: shadows and a dark putter don't count). Connected components with area and second moments.
3. **Filter:** expected radius from the pose at the middle of the zone. At rest: 0.5–1.6× the expected area, round (major/minor axis ≤ 1.35), minor axis std 0.33–0.66 r. Moving: 0.35–7× the area (blur), minor axis std 0.28–0.72 r (a streak keeps the ball's width; a putter head is narrower across its motion).
4. **Printed mat lines:** pixels whose background is more than 60 levels above the mat are line. Inside the ball's outline (a disk, or a capsule along the blur) they count as ball; elsewhere they're ignored. Tested with the ball crossing a line (`BallTrackerTests`, 1° left): 0.14° direction error, the worst case.
5. **Zone band and direction (Dec 16 2026, after the first real putts):** only pixels whose mat position is inside the band (the reference marks' box, 0.5 m behind, 0.35 m ahead, 9 cm beside the lines) count; rug, shoes and furniture outside it are never looked at. A ball at address must sit within 3 cm of the lines and behind the first mark. A launch must be ahead of the address toward the hole within a ±20° cone, so the putter going back in the backswing is ignored. While tracking, the blob furthest along the mat wins (the ball leads the putter). A blob covering the address spot (putter resting against the ball, merged into one blob) keeps the ball "present". Real-shot failures that drove this: putter alignment stripe followed backward (shots 1, 5), a rug blob taken as the ball (shot 2), the putter followed through the stroke (shot 3). `testWhiteStripedPutterWithBackswing`: 2–3 cm white stripe resting 3 mm behind the ball, 15 cm backswing: speed within 1.2%, direction within 0.04°.
6. **States:** searching → a round ball still within 2.5 px for 0.4 s → **ready** (address = mean of the still frames) → a ball-shaped blob more than 0.4 r off the spot, confirmed by a second one further out → **tracking**: constant-velocity prediction, gate max(3 r, ½·v·dt + 2 r). Ends after 3 frames and at least 0.1 s without the ball (a shadow or the putter can hide it for a few frames at 60 fps), 1 s, or when it stops. Only points up to 15 cm past the last reference mark go into the fit: the calibration is measured between the marks, and points near the picture's edge scattered ±7 mm on real putts. "Check for ball" (B or R) relearns the mat; a ball already lying there is painted out of the background (the mask is thinned 3 px first, so a ball touching a printed line still counts as round). A ready ball missing for 1.5 s was picked up. A "putt" seen in under 4 frames that never got a ball's width past the address is a nudge (the putter tapping the ball while lining up): no shot, the ball is found again where it sits.

## 6. Sub-pixel center

- **Built (Dec 2026):** brightness-weighted centroid for both, two passes, weights = (frame − background − 14) / (0.75 × peak), clamped 0…1, line pixels filled in (section 5). The sharp-ball circle fit below is not built: the centroid meets the targets on rendered clips.

- **Sharp ball** (elongation < 1.15): sample edge points along radial rays from the coarse center and fit a circle (Kasa fit, then refine with geometric least squares).
- **Blurred ball** (streak): use the intensity-weighted centroid of the ball's difference blob. For a symmetric streak that's the ball's position at mid-exposure. Treat it as the frame's timestamp (a constant offset cancels out in speed).
- Undistort the center, then ray-cast to the ball-center plane (section 3). Output is `(x, y)` in meters on the mat, plus `t` in seconds.

## 7. Trajectory fit

**Built (`ShotFit`, Dec 2026):** total least squares line through the points and the address, two passes of outlier removal (3 × MAD, at least 1.5 mm). Distance along the line from the address vs time: **skid then roll** (Dec 16 2026, from the owner's first real putts). The ball slides off the face at a high deceleration until friction has spun it up, then rolls. Model: deceleration a1 until t_c, then a2; t_c searched every 2.5 ms, each phase ≥ 5 points, chosen over a single constant deceleration by BIC (so noise doesn't buy a skid). Needs ≥ 8 points over ≥ 0.15 s; fewer → linear with a nominal 0.25 m/s² (the owner's mat). Points whose blob is under 60 % of their neighbours' size (dimmed by a shadow) are dropped, then one pass of along-line outliers (3 × MAD, at least 1.5 mm). Points within one ball diameter of the address are skipped: there the putter still touches or covers the back of the ball and pulls the centroid forward, which looks exactly like a skid (rendered clips read 35 % high before this). **Launch speed:** with no skid seen, the skid is assumed to have ended before the first usable point (every real putt fast enough to show one does skid; on slow putts it's over within a few centimeters, inside the skipped zone): the parabola's speed at the address is the roll-out speed, the roll speed at the end of the skid is that ÷ √(1 + (49/25 − 1)·a_roll/a_skid) with a nominal a_skid of 2.5 m/s², and launch = roll speed × 7/5 (moves ±1.5 % for a_skid 1.5–3.5). With a skid seen, **roll speed at t_c × 7/5**: the launch speed of a ball without spin that rolls the same way. Reason: on a slow putt the skid lasts about 6 frames at 60 fps and the putter covers the first 3, so extrapolating the skid back to impact is ±5–10 %; the roll is pinned by dozens of points, and it's the roll that decides where the ball stops. A putt struck with topspin (rolls at more than 5/7) shows a higher "equivalent" speed than it left the face with, but its distance is predicted right. The straight extrapolation is saved as `extrapolatedSpeedMps`, the roll speed as `rollSpeedMps`. **Roll-out speed** (`rollOutSpeedMps`): the roll traced back to the address, √(v_R² + 2·a_roll·skid distance); the speed a ball rolling all the way would need there to stop at the same place. Everything about distance (mat fit, "rolls X ft", the sim) uses it, never the launch speed: launch speed includes the energy the skid burns. Build 30–31 reported launch speed for putts with a seen skid and roll speed for the rest, so two putts that stopped together could read 30–40 % apart and the tape fit mixed two scales; fixed in build 32.

Owner's mat, build 31 (`fixtures/real-shots/2026-12-16-build31`, test `testRealPuttsTapeBuild31`, 10 putts with tape readings, 0.56–1.66 m): launch ÷ roll-out speed is 1.29–1.34 on every putt, skid seen or not. On roll-out speed the tape gives rolling resistance 0.251 m/s² (stimp-equivalent 21.9 ft, a fast mat; the camera's own in-zone roll decelerations, 0.21–0.36, agree, which also confirms the distance scale) with 8.4 % RMS on distance; putts with and without a seen skid agree (0.250 vs 0.248). The residuals trend with speed: faster putts stop shorter than a constant predicts. Resistance growing with speed, 0.145 + 0.225·v m/s², fits the tape to 3.7 % RMS; the camera's in-zone decelerations show the same trend (0.34–0.36 on the fastest putts, 0.21–0.24 on the slowest). That's the carpet, not the tracker; the sim's greens use constant resistance. Shots 2 and 3 were real putts lost after 2 frames (the blob was 40–55 % bigger than the ball: something merged with it right after impact; not diagnosed). Shots 5 and 6 were nudges at address (2–3 sightings, under 3 cm from the address) that showed "re-hit"; now ignored (§5).

Owner's mat, build 30 (`fixtures/real-shots/2026-12-16`, test `testRealPuttsFit`): skid 0.12–0.25 s at 2.8–3.6 m/s² (sliding friction ≈ 0.3), then roll at ≈ 0.22–0.24 m/s². Where the skid was long enough to extrapolate (the hard putts), roll speed ÷ launch speed was 0.71–0.72, the 5/7 rule. A single parabola through those points read normal putts 20–25 % slow (0.98 m/s for a ≈ 1.28 m/s putt) and rejected hard ones: they need over 3 m/s² early, the old cap, and the parabola missed by 6–13 mm ("timing uneven"). Now all eight fit with 0.2–0.7 mm along-line scatter. Rejected ("Re-hit: …") under 4 points, under 0.05 s, more than 3 mm across or 4 mm along, or rolling the wrong way. Rendered-clip results with the skid model and the impact frames skipped (`BallTrackerTests`): no skid, 30 and 60 fps, 0.8–3.5 m/s: speed +0.2 % to +0.6 %, direction within 0.15° (the earlier +0.5–1.1 % bias was the impact frames). Skid at 2.5–3.6 m/s², 60 fps, 1.0–2.9 m/s: within 0.5 %; 30 fps 1.3 m/s: −1.6 %. Topspin putt rolling at 0.8 of launch: the spin-free equivalent within 0.3 %. Striped putter with backswing: within 0.35 %. Rendered-clip results before the skid model (`BallTrackerTests`, owner's setup: 1080p, 57 in up, printed lines, putter, blur 1/60–1/250 s): speed +0.5% to +1.1% (a small consistent overestimate, not yet explained), start direction within 0.15°, at 30 and 60 fps, 0.8–3.5 m/s.

**Mat speed from tape readings (Dec 2026):** after a putt the golfer can type where it stopped (start mark to back of ball, plus one ball radius). `MatSpeedFit` fits rest distance = k·v² (relative least squares) and reports the effective stimp and the RMS relative miss. The skid at launch doesn't break the model: it also scales with v², so it folds into the effective resistance. A small camera speed bias folds in too, so finish predictions stay right even if the speed reads 1% high. Readings are saved in the shot bundle (`measuredRestDistanceM`).

Inputs: tracked points from about 2 in to 24 in past address. Skip any point within 1 ball diameter of the putter blob.

1. **Direction:** fit a line through all `(x, y)` points by total least squares (PCA). Start direction = angle between that line and the mat target line. Positive = right of target for a right-handed golfer. Store it signed and make handedness a setting.
2. **Speed:** project points onto the fitted line to get distance along it, `s(t)`. Fit `s(t) = s0 + v0·(t − t0) − ½·a·(t − t0)²`.
   - Before carpet calibration: fit `a` freely, clamped to ≥ 0.
   - After carpet calibration: fix `a` to the carpet value and fit only `s0`, `v0`.
3. **Impact time:** solve for the time when `s(t)` equals the ball's address position. Launch speed = speed at that time. This gives sub-frame impact timing.
4. **Confidence:** point count, RMS residual (mm), and lateral residual. Reject when: fewer than 5 points, RMS > 2 mm, or the point spacing is irregular (dropped frames in the window). Tell the golfer why ("not enough frames, ball too fast for this camera" / "tracking lost").

Expected point counts: at 30fps a 6.5 ft/s putt crosses 22 in in about 0.28 s, so about 8 points. At 60fps about 16. Both are enough with a good fit.

## 8. Putter tracking (Phase 3)

- Two bright fluorescent dot stickers on top of the putter head, at the heel and toe ends of the top line. Dots survive motion blur better than ArUco markers.
- At address, record the dot line's angle as "square" (the golfer can't stick them on perfectly square).
- Per frame: find both dots, midpoint = putter position, dot line angle minus the square offset = face angle.
- **Tempo:** takeaway = first frame the midpoint moves > 5 mm away from address. Top = point furthest back along the target line. Impact = ball impact time from section 7. Backstroke = top − takeaway, forward = impact − top, ratio = backstroke / forward.
- **Path:** direction of the midpoint's motion over ±3 cm around impact (line fit), relative to the target line.
- **Face at impact:** interpolate the measured face angle between the frames on either side of impact. Also compute `face_est = (start − (1 − k)·path) / k` with `k = 0.85` (tunable). Show both. Always label it "est."

## 9. Test fixtures

Build a fixture generator in Swift (a `PuttCore` test helper or a small command-line target in `tools/`): render synthetic overhead frames with a known camera pose and lens distortion, a ball moving at known speed and direction with deceleration, motion blur from a configurable exposure, sensor noise, a putter-shaped occluder near impact, and optional dropped frames, and a rolling-shutter readout time. Each fixture ships with its true values. The renderer must not share camera-projection code with the tracker (ray-trace the sphere independently), so a shared bug can't pass both.

**Tracker tests must show**, across 30fps and 60fps fixtures at speeds 0.5–3.0 m/s: direction error ≤ 0.2° and speed error ≤ 1% on clean fixtures. That leaves headroom for the ±0.5° / ±3% real-world targets.

Real clips recorded by the owner go in `fixtures/real/` with tape-measured stop distances as ground truth.
