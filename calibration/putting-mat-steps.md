# Putting mat: first test, step by step

What you need: the mat, the desk clamp arm, the iPhone, a USB-C cable, a steel ruler (1/16 in marks), a ball, a marker for the X.

## 1. Install the new build (once)

1. GitHub → Actions → newest green **build** run → download **PuttInWork-buildN** (N = the run number).
2. Terminal:
   ```bash
   bash ~/Downloads/PuttInWork-buildN/install.sh
   ```
3. When macOS asks about the camera, click **Allow**.

## 2. Lay the mat

1. Lay it flat on a hard floor and tape down both ends so it can't creep or ripple.
2. Mark the X between the two lines at the 1 ft mark. That's where the ball always starts.
3. Turn on the room lights. Brighter is better. Keep lamps out of the camera's view.

## 3. Mount the phone

1. Plug the phone into the Mac with the cable. Wired is steadier than wireless.
2. Put it in landscape, screen up, camera pointing straight down.
3. Put the lens 55–57 in above the mat, over the 2½ ft mark. If the arm only reaches 48 in, put it over the 2 ft mark instead.
4. The lines should run left to right in the picture, with the ball end on the left.
5. Keep the desk, the arm and your feet at address out of the picture.

The app turns Center Stage off by itself. Don't zoom.

## 4. Measure (once, unless the mat moves)

Measure center of line to center of line, to 1/16 in:

- **Line spacing:** the gap between the two printed lines, measured at the 2 ft mark (about 2 3/16).
- **Mark 1 → mark 2:** along one line, from the 2 ft mark to the 3 ft mark (about 12).
- **Mark 1 → mark 3:** along the same line, from the 2 ft mark to the 4 ft mark (about 24).

Type exact readings, such as `2 3/16` or `12 1/16`. Don't round to the nominal number.

## 5. Mat setup in the app

1. Choose **Mat setup** → **Reference marks** → **Putting mat (printed foot marks)**.
2. Pick the iPhone in **Camera**.
3. Type the 3 measurements into the fields.
4. Click **Show camera**. Adjust the phone until:
   - the lines run left to right;
   - the X is near the left edge;
   - the 2, 3 and 4 ft marks are fully in the picture.

   Close the camera view when it looks right.
5. Click **Click the marks…**. Click each spot where a foot mark crosses a line, in this order:
   1. top line: 2 ft, 3 ft, 4 ft
   2. bottom line: 2 ft, 3 ft, 4 ft

   The app snaps each click to the exact crossing.
6. When it says **Mat solved: Return to save**, press Return.
7. Check the error number. Under 0.6 px is good. If it says the distances don't match, re-measure, then redo steps 5 and 6.

The lens calibration you already did still counts (same phone, same resolution). Only redo it if the app says there's no usable lens calibration.

## 6. Putt

1. Leave the mat clear. Under **Putt test**, pick the iPhone and click **Open putt test**.
2. Wait for **Put a ball on your spot**. Set the ball on the X.
3. Wait for **Ready: putt**, then putt.
4. The screen shows ball speed (mph), start direction (degrees left or right of the lines) and roll-out distance at stimp 10.
5. Then pick up the ball or set down the next one. The app finds it by itself.

Keys:

| Key | Action |
|---|---|
| ↑ / ↓ | change stimp |
| R | relearn the empty mat (use it if lights changed or it acts confused) |
| Esc | close |

If a putt shows **Re-hit**, the app didn't get a clean read. Putt again.

The timing line at the bottom shows the real frame rate. It should be close to 30 or 60, with few drops.

## 7. Dial in the mat's speed (tape readings)

The camera measures launch speed. Where the ball stops depends on the mat. Measure real finishes and the app fits your mat's speed.

1. Putt to about 2, 4 and 6 ft, a few of each, mixed. Keep every putt on the mat: if a ball reaches the end or rolls off, skip it.
2. After each putt that stops on the mat, run a tape from the center of the X to the **back of the ball** (the edge nearest the X). Read it to 1/4 in.
3. Type it in the box under the result, e.g. `47 1/4`, and press Return. The app adds half a ball, so the distance is center to center.
4. After 3 or more readings it shows **Your mat: stimp X.X** and how closely it predicts your finishes. Click **Use stimp X.X for the roll-out**. It's remembered next time.
5. Typed a wrong number? Click **Clear** and type it again. Only the latest putt takes a reading.

Each putt's line in the list then shows how far the real finish was from the model's prediction. Good is within about ±3%. If short putts all come up long and long putts all come up short (or the reverse), send the shots folder: the simple roll model needs work.

The readings are saved in each shot file.

## Every session after this

1. Choose **Mat setup** → **Check mat** before putting. If anything moved, it tells you. Then redo step 5.

## Quick checks for the first night

1. **Straight putt:** putt straight along the lines several times. Direction should read within about ±0.5° of 0.0.
2. **Aim test:** aim a putt clearly left. It should read left.
3. **Speed test:** a putt that rolls out about 8 ft on the mat should show a roll-out in that range at a stimp near your mat's speed. Use ↑/↓ until the roll-out matches where the balls stop. That number is your mat's stimp.

## Send back

1. Click **Open shots folder**. Zip the folder for tonight's date.
2. Take a screenshot of the putt test window.
3. Take a screenshot of the Mat setup result line.
4. Send all three.
