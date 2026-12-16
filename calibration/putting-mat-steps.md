# Putting mat: first test, step by step

Diagram: [putting-mat-setup.png](putting-mat-setup.png). The ball starts on the **2 ft mark**. The reference marks are the **3, 4 and 5 ft** marks.

What you need: the mat, the desk clamp arm, the iPhone, a USB-C cable, a steel ruler (1/16 in marks), a tape measure, a ball, a marker for the X.

## 1. Install the new build (once)

1. GitHub → Actions → the newest green **Build** run (build 27 or later) → download **PuttInWork-buildN**.
2. Terminal:
   ```bash
   bash ~/Downloads/PuttInWork-buildN/install.sh
   ```
3. When macOS asks about the camera, click **Allow**.

## 2. Mat

1. Tape both ends down flat so the mat can't creep or ripple.
2. Mark the X between the two lines on the 2 ft mark. The ball always starts there, centered on the X.
3. Stand on the side away from the desk. Right-handed, you putt toward the 9 ft end.
4. Turn on the room lights. Brighter is better. Keep lamps out of the camera's view.

## 3. Phone

1. Plug the phone into the Mac with the cable.
2. Landscape, screen up, camera pointing straight down.
3. Lens 55–57 in above the mat, over the 3½ ft mark, centered between the lines.
   - If the arm only reaches 48 in: center it over the 3 ft mark and use only the 3 and 4 ft marks.
4. Keep the desk at least 8 in from the edge of the mat, so it stays out of the picture.

The app turns Center Stage off by itself. Don't zoom.

## 4. Measure (once, unless the mat moves)

Measure center of line to center of line, to 1/16 in:

- **Line spacing:** the gap between the two printed lines, measured at the 3 ft mark (about 2 3/16).
- **Mark 1 → mark 2:** along one line, from the 3 ft mark to the 4 ft mark (about 12).
- **Mark 1 → mark 3:** along the same line, from the 3 ft mark to the 5 ft mark (about 24). Leave this blank if you use the 48 in setup.

Type exact readings, such as `2 3/16` or `12 1/16`. Don't round to the nominal number.

## 5. Mat setup in the app

1. Open **Mat setup** → **Reference marks** and choose **Putting mat (printed foot marks)**.
2. Choose the iPhone under **Camera**.
3. Type the 3 measurements.
4. Click **Show camera** and adjust the phone until all three of these hold:
   - the lines run left to right;
   - the X is near the left edge;
   - the 3, 4 and 5 ft marks are fully in the picture.

   Then close the camera view.
5. Click **Click the marks…** and click each spot where a foot mark crosses a line, in this order:
   1. top line of the picture: 3 ft, 4 ft, 5 ft
   2. bottom line of the picture: 3 ft, 4 ft, 5 ft

   The app snaps each click to the exact crossing.
6. When it says **Mat solved: Return to save**, press Return.
7. Check the error it shows: under 0.6 px is good. If it says the distances don't match, re-measure and click again.

Your existing lens calibration still applies (same phone, same resolution). Redo it only if the app says there's no usable lens calibration.

## 6. Putt

1. With the mat clear, click **Open putt test** under **Putt test** (with the iPhone chosen).
2. Wait for **Put a ball on your spot**, then set the ball on the X.
3. Wait for **Ready: putt**, then putt.
4. The screen shows:
   - ball speed in mph;
   - start direction, in degrees left or right of the lines;
   - roll-out distance on a stimp 10 green.

Set the next ball down and it's picked up automatically.

**Keys:**

| Key | Action |
|---|---|
| ↑ / ↓ | stimp |
| R | relearn the empty mat (use it if the light changes) |
| Esc | close |

**Re-hit** means it didn't get a clean read, so putt again. The timing line at the bottom should read close to 30 or 60 fps with few drops.

## 7. Dial in the mat's speed (tape readings)

1. Putt rolls of about 2, 4 and 6 ft: a few of each, mixed. They stop near the 4, 6 and 8 ft marks.
2. Keep every ball on the mat. The mat ends about 7 ft 4 in past the X. Skip any putt that reaches the end.
3. After each putt that stops on the mat, run a tape from the center of the X to the **back of the ball** (the edge nearest the X). Read it to 1/4 in.
4. Type the reading in the box under the result (e.g. `47 1/4`) and press Return. The app adds half a ball, so the distance it uses is center to center.
5. After 3 or more readings it shows **Your mat: stimp X.X** and how well it predicts your finishes. Click **Use stimp X.X for the roll-out**. The app remembers it.
6. Typed a wrong number? Click **Clear** and type it again. The box always goes with the latest putt.

Good is within about ±3%. If short putts all come up long and long putts all come up short (or the reverse), send the shots folder.

## Every session after this

Run **Mat setup** → **Check mat** before putting. If anything moved, it tells you, and you redo step 5.

## First-night checks

1. Putt straight along the lines several times. Direction should read within about ±0.5° of 0.0.
2. Aim one clearly left. It should read left.
3. Do the tape readings in step 7.

## Send back

1. Click **Open shots folder** and zip tonight's folder.
2. Take a screenshot of the putt test window.
3. Take a screenshot of the Mat setup result line.
