# TRACKING.md

How the camera turns a putt into numbers. Accuracy targets are in `SPEC.md`: start direction ±0.5°, ball speed ±3%.

## 1. Camera setup

- Camera points straight down, 3–4 ft above the surface. At that height a GoPro covers several feet, and at 1080p the ball is roughly 50–70 px across. That's plenty.
- Tracking zone: from about 4 in behind the ball to 24 in in front of it, plus some width for putter tracking.
- The camera must not move during a session. If marker positions drift by more than 2 px between frames, warn and pause.
- **Orientation (rolling shutter):** mount the camera so the target line runs along the image's long (horizontal) axis. See section 4.
- **GoPro checks before calibrating:** confirm the camera offers (a) stabilization off, (b) a Linear lens. Stabilization that can't be turned off is a blocker: it warps each frame differently and no lens calibration can undo that. No Linear is fine (fisheye model). GoPro is for recorded clips only; live uses the iPhone (Continuity Camera), which needs its own lens calibration and readout-time measurement.

## 2. Lens calibration (once per camera + resolution + lens mode)

GoPro lenses are heavily distorted. Without correction, straight lines bend and measured speed and direction drift across the frame.

**Procedure (owner does this once):**
1. Print a checkerboard (9×6 inner corners, 25 mm squares) and tape it flat to a stiff board. Measure a square with a ruler to confirm print scale.
2. Record a 30-second video in the exact mode used for putting (e.g. GoPro 2.7K60 Linear, and separately the iPhone Continuity Camera at 1080p60). Move the board through the whole frame, including corners and edges, at different tilts.
3. Drop the video onto the app's **Lens Calibration** screen.

**Calibration requirements (in-app, OpenCV via the bridge):**
- Pull ~40 sharp frames spread across the clip, detect corners with sub-pixel refinement.
- Use the `cv2.fisheye` model for Wide lens footage and the standard model for Linear.
- Output `{ model, width, height, K, D, rmsPx }`. Target `rmsPx < 0.5`. Warn above 1.0.
- Webcam mode and recorded mode get separate files. They crop differently.

The app undistorts **points** (marker corners, ball centers), not whole frames. That's cheaper and more precise.

## 3. Mat markers and pose (every session)

- 4 ArUco markers (4×4 dictionary, IDs 0–3), printed at a known size (default 80 mm) with a printed 100 mm check line. The app generates the print sheet.
- Layout, seen from the golfer's address position:
  - 0 = back-left, 1 = back-right (behind the ball)
  - 2 = front-left, 3 = front-right (toward the target)
- Rectangle about 16 in wide × 30 in long. The target line runs parallel to the long sides, through the middle. Put a strip of tape on the carpet along that line so the golfer aims at the same line the app uses.
- **Measuring:** the owner enters the 4 side lengths and 2 diagonals between marker centers. The app solves the marker positions by least squares and reports the residual. Above 3 mm, ask them to remeasure.

**Pose:**
1. Detect all 4 markers (16 corners). Undistort corner pixels with the lens calibration.
2. Fit a homography from mat-plane coordinates to normalized image coordinates.
3. Decompose with K to get camera rotation and translation (Zhang's method: `[r1 r2 t] = λ K⁻¹ H`, `r3 = r1 × r2`, re-orthonormalize with SVD).
4. Show reprojection error in the test screen. Target < 1 px.

**Parallax correction (required):** the ball's center sits 21.3 mm above the mat. Mapping ball pixels onto the mat plane makes every distance about `h / H` too large, roughly 2% at 1 m camera height, which is a 2% speed bias. Instead, intersect each ball-center ray with the plane `z = 0.021335 m`.

## 4. Frame timestamps

- **Recorded file:** `AVAssetReader` with `AVAssetReaderTrackOutput`, reading every frame (no playback, no drops). Timestamp = each sample buffer's presentation time. Don't trust the nominal fps. Read it from the frames.
- **Live:** `AVCaptureVideoDataOutput`. List the device's formats, pick the highest frame rate at ≥ 1080p, and lock `activeVideoMinFrameDuration`/`activeVideoMaxFrameDuration` to it. Timestamp = the sample buffer's presentation time (host clock). Count drops via `captureOutput(_:didDrop:from:)`. Set `alwaysDiscardsLateVideoFrames = false` while a shot is being tracked.
- Show what the camera actually delivers in the test screen: format, fps, dropped frames.
- **Rolling shutter.** GoPros and most webcams read the sensor row by row over a readout time `τ` (often 5–20 ms). A point in image row `y` was captured at `t_frame + (y / H) · τ` (`H` = image height in rows; sign depends on readout direction). The ball's path is unaffected (each center is a real position), but its timestamps are skewed. Motion along the readout direction scales measured speed by about `1 ± v·τ / H_m` (`H_m` = frame height on the mat): at 2.5 m/s, τ = 15 ms, H_m = 1 m that is ~4%, more than the whole speed budget. Motion across rows is nearly unaffected (~0.3% at a 5° start line). So:
  1. Mount the camera with the target line along image rows (section 1).
  2. The tracker timestamps each ball center with its row: `t = t_frame + (y / H) · τ`.
  3. Measure `τ` per camera mode, stored with the lens calibration: film a mains-powered LED or fluorescent light up close (it flickers at 120 Hz in the US). With a fast shutter, the frame shows horizontal bands; `τ = H · (1/120) / rowsPerBandPeriod`. Until `τ` is measured, assume 0 and keep the orientation rule.
- **Timing check (test screen):** film a phone showing a millisecond stopwatch for 10 s. The app's timestamps must agree with the stopwatch within 1%.

## 5. Ball detection

Runs on the vision queue (off the main thread) on a crop around the tracking zone. Work on the luma plane of the pixel buffer where possible to avoid color conversion.

1. **Background:** capture the empty zone at session start, and update it slowly when no ball or motion is present.
2. **Candidates:** difference from background plus a "bright, low-saturation" mask for a white ball. Threshold, clean up, find blobs.
3. **Filter:** expected radius in px comes from the pose (ball diameter 42.67 mm). Keep blobs within ±25% of expected area. For still blobs require circularity > 0.8. Moving blobs may be elongated by blur.
4. **Tracking:** after launch, predict the next position with constant velocity and search a window around it. Reject blobs touching the putter blob or the frame edge.

## 6. Sub-pixel center

- **Sharp ball** (elongation < 1.15): sample edge points along radial rays from the coarse center and fit a circle (Kasa fit, then refine with geometric least squares).
- **Blurred ball** (streak): use the intensity-weighted centroid of the ball's difference blob. For a symmetric streak that's the ball's position at mid-exposure. Treat it as the frame's timestamp (a constant offset cancels out in speed).
- Undistort the center, then ray-cast to the ball-center plane (section 3). Output is `(x, y)` in meters on the mat, plus `t` in seconds.

## 7. Trajectory fit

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
