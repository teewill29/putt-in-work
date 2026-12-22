# SPEC.md

## Goal

Practice putting at home with feedback accurate enough to improve real-course performance. The long-term goal is a fuller golf sim. The near-term goal is a putting sim with three modes.

## What gets measured

| Metric | Phase | Source | Notes |
|---|---|---|---|
| Ball speed at launch | 1 | Ball tracking | Primary input to the sim |
| Start direction vs. aim line | 1 | Ball tracking | Primary input to the sim |
| Tempo (backstroke time, forward time, ratio) | 3 | Putter marker | Timing only, works fine at 30fps |
| Putter path through impact | 3 | Putter marker | Rough at 30fps, decent at 60fps |
| Face angle at impact (estimated) | 3 | Derived | Worked out from start direction and path. Always labeled "est." |
| Impact location on face | Later | Not planned for v1 | Needs a side camera or much higher fps |

### Accuracy targets

These come from what affects makes and misses:

- **Start direction: ±0.5°** (from 10 ft, 1° is about 2.1 in, roughly the cup's radius)
- **Ball speed: ±3%** (roll distance scales with speed squared, so 3% speed is about 6% distance)
- **Carpet validation: median stop-distance error under 6% of putt length** over 20 putts (see below)

Results that miss confidence thresholds are rejected, not shown.

## Input sources

1. **Recorded file.** A video clip (camera and mode to be chosen; the GoPro is shelved) is dropped onto the app. The app finds every putt in the clip, analyzes each one, and replays them in the sim. Used for review sessions and for validating the tracker.
2. **Live camera.** Any camera AVFoundation sees. The app picks the highest frame rate the camera offers. Used for live play. The GoPro is shelved (its webcam mode needs a paid desktop app). Live camera: the owner's iPhone 15 as a Continuity Camera (1920×1080 at 60 fps, confirmed visible in build 1), ideally wired over USB-C, Center Stage off. Its frame delivery and drops must be measured on the test screen before trusting it.
3. **iPhone tracker (Phase 6, on hold).** A small iPhone app runs the same `PuttCore` tracking at 240fps and sends shot data to the Mac over the local network.

All sources feed the same pipeline through a `FrameSource` protocol that yields `Frame { pixelBuffer, timestampSec }`. The iPhone tracker sends finished shots instead of frames.

## Screens

Two windows: the **TV window** (fullscreen on the external display) shows Play and the shot card. The **control window** on the Mac's screen holds everything else.

- **Setup:** pick a camera or file, load lens calibration, place markers (the putting mat's printed foot marks, or tape crosses; see TRACKING.md section 3), enter the measured distances.
- **Test screen:** live overlay of detected markers, ball outline, mat grid, real fps, dropped frames, px per inch. A "roll a ball" check shows speed and direction for each roll. Built as the "Putt test" window (Dec 2026): speed in mph, start direction in degrees left/right, roll-out on a chosen stimp, the putt's points, fps and drops, a shot bundle saved per putt.
- **Play:** the sim view (big), with a small camera preview corner and a shot card (speed, start line, result).
- **Stats:** history, trends, CSV export.
- **Settings:** stimp, units, green, controls.

**Final layout (owner, Dec 16 2026):**
- **TV window (above the Mac):** the sim, GSPro-style: the green, the roll, and the shot numbers on screen.
- **Mac window, split view:** left = the live camera feed with the tracking overlay (zone band, ball, track), so he can spot-check when something isn't reading. Right = **slow-motion replay** of the last putt (contact and roll) once it's done, with the numbers under it: ball speed, start line, and from Phase 3 putter speed, path, tempo and estimated face angle.
- Replay source: the app keeps the last ~3 s of the tracking-zone crop in memory (luma, about 0.8 MB a frame at the current crop, ~140 MB for 3 s at 60 fps; color would cost ~1.5× more) and plays it at ¼ speed with the ball's track drawn on. At 60 fps contact itself is 1–2 frames, so the replay shows the strike and launch, not the face compressing the ball. A faster camera would make it smoother.
- **Changed (owner, Dec 16 2026, for build 48):** no split replay on the Mac. The replay is an **overlay on the TV**: after each putt the camera replay of the strike and roll (slow motion, ball track drawn on) plays in a panel over the sim and loops until the next ball is set at address, then closes. The Mac window keeps the live feed.
- Builds in stages: the live feed exists (Putt test). Replay + numbers panel come with the Play screen (Phase 1). Putter numbers need putter tracking (Phase 3); until then the panel shows ball numbers only.

## Shot detection (live and file)

State machine:

`IDLE → BALL_READY → STROKE → TRACKING → RESULT → (ball removed / new ball placed) → BALL_READY`

- **BALL_READY:** a ball sits still in the address zone for 0.5 s.
- **STROKE:** motion near the ball (putter). Start recording putter frames.
- **TRACKING:** the ball has moved more than 1 cm from address. Track until it leaves the zone or 1.5 s passes.
- **RESULT:** fit, check confidence, simulate, show.

## Aim

The mat's target line (defined by the markers) is "straight." On screen, the golfer sets the aim direction on the virtual green (arrow keys / clicker). A putt that starts 0.4° right of the mat line starts 0.4° right of the on-screen aim.

## Look on the TV (Phase 1 onward)

The owner wants the putting view to work like the putting screens in commercial golf sims, with GSPro as the reference he knows. Use it for **conventions** only. Our own art, colors and layout; no GSPro assets, branding or copied screens.

- **Slope grid:** a grid laid over the green, with dashes on the grid lines that flow downhill. Faster, denser dashes mean steeper slope, colored by steepness. Readable from 8 ft. Toggleable: off = honest practice. Replaces the plain "slope arrows / heat map" idea below.
- **Flag:** pin and flag at the cup, with the distance to the hole always on screen.
- **Aim point marker:** a marker on the green where the putt is aimed, moved with the arrow keys. A line from the ball to it, its offset from the hole (e.g. "2 cups left"), and the putt starts along that line (see Aim). Default: at the hole.
- **Camera:** behind the ball, looking at the hole, high enough to see the break. **Changed after build 58 (owner):** zoomed out like GSPro. The camera backs off from the ball until the cup, the 7 ft flagstick and the aim pole all sit below the top HUD and inside the side tiles, with the ball at 80 % down the picture: about 5 m back and 2 m up, 24° above the ball, at every distance.
- **Shot card:** ball speed, start line vs. aim, distance rolled and the result, big enough to read from 8 ft.
- Built in SceneKit behind the render protocol; the grid and markers come from the green's height field, not from art.

## Modes

### 1. Distance drill (Phase 1)

- Flat green by default, stimp selectable (8–13, default 10).
- Target distance: fixed, random within a range, or ladder (3, 6, 9... ft).
- Feedback per putt: where it stopped, distance error (long/short), start line error, made/missed if a cup is shown.
- Session stats: average leave distance, % inside 3 ft, speed consistency (standard deviation), start line dispersion.
- **Gate drill:** virtual gate a few feet out; shows start line hits.
- **Built (Dec 16 2026, build 34), after the owner confirmed the numbers against his tape:** "Distance drill on the TV" in the Putt test window opens the green full screen on the TV (in a window when no TV is connected). The Putt test window stays the Mac screen: live feed, numbers, tape entry, plus the drill's controls. Modes: same distance (↑/↓ ±1 ft), ladder 3–30 ft in 3 ft steps, random whole feet 5–25 ft. Green speed: stimp 4–30 in half steps, default 10, and a "Your mat" button (the measured mat speed) for checking the TV against where the real ball stops. Each putt's roll-out speed (TRACKING.md §7) and start line roll on the virtual green with the cup in play (PHYSICS.md §3); the card shows result (holed, or long/short and left/right), ball speed, start line, distance rolled. Session stats as above, spread = standard deviation. The next hole comes up when the next ball is placed (or Return / Page Down / Space). Not built yet: the gate drill, the aim point marker (aim is always the hole), the slow-motion replay, saving sessions.
- **Mat vs green:** the owner's mat is about stimp 22 (a = 0.25 m/s²); a stimp 10 green is twice as slow, so a putt that rolls 10 ft on the mat rolls about 4.6 ft on the green. Distance on the green = (roll-out speed)² / (2 × the green's rolling resistance).

- **Ladder (owner, Dec 16 2026, Phase 2):** rungs 3, 6, 9 … 30 ft. Earn the next rung: a putt that finishes inside the zone (holed, or a leave within max(1 ft, 10 % of the rung's distance): 1 ft at 3–9 ft, 1.2 ft at 12 ft, 3 ft at 30 ft) moves up a rung; a miss repeats the rung. Score = putts used to clear all 10 rungs (10 is perfect); the best score is kept. The plain one-putt-per-rung ladder from build 34 stays as a warm-up.

## Phase 2 decisions (owner, Dec 16 2026)

- **Realism** is the look: the green should look like a real green, not a game board. First pass: green and ball (grass texture, mowing stripes, real lighting and soft shadows, dimpled ball, cup with liner and depth, fringe collar), then the surroundings (trees, sky, bunkers) in a later pass. Budget: the owner's Iris Plus 650 at the TV's resolution, 60 fps while the ball rolls, tracking never starved of CPU. Textures are generated in code or CC0, nothing from another product.
- **Phase 1 leftovers folded in:** session saving (every putt of every drill and hole, with CSV export) is built alongside Phase 2. The guided carpet validation screen comes later; the owner's tape putts in the Putt test window already validated the mat (build 31–32, TRACKING.md §7).

- **Built (Dec 16 2026, build 36; look reworked in build 37 after the owner's TV photos):** "Green on the TV" in the Putt test window, with five modes: same distance, climb the ladder (rules above, zone ring drawn around the cup, best score kept), ladder 3–30 ft, random 5–25 ft, and 18 holes. The drill plays on a flat practice green; 18 holes generates a course of sloped greens (`GreenGenerator`, first putts 8–45 ft, par 2, pick-up at 6, off the green by more than 1.5 m = back to the edge +1 stroke; **changed after build 47:** past the 0.9 m fringe into the rough = +1 stroke and replay from the same spot) and the next putt starts where the ball stopped. Look: height-mapped turf with a grass texture, mowing stripes, collar and rough, sun with soft shadows, sky and a tree line, dimpled ball, cup decal on the slope, flagstick with flag. Slope grid (G): white 1 m grid lines draped on the green plus a dash in each square pointing straight downhill, longer and warmer as it gets steeper (blue < 1 %, teal 1–2, yellow 2–3, orange 3–4, red > 4 %), flowing downhill. Build 36's grid (8 mm lines, pale dashes) was invisible from 8 ft; build 37 uses 2 cm lines and 5 cm dashes. Heights are drawn 2× taller than they are (`SceneKitGreen.relief`) and the sun sits 35° up from the side, so slopes show in the shading; physics, the ball's path and every number use the true heights. Turf is lit without shine (build 36's physically based turf reflected the sky at the camera's low angle and looked cyan on the TV). Aim marker: ←/→ move it half a cup, A puts it back on the hole; the ball's start line is measured from it. HUD: distance, hole and stroke, inches up or down, "plays like" (with the grid on), aim in cups, score to par; scorecard at the end. Every putt is saved to Sessions/<date>.json and .csv ("Open sessions folder"). Not built yet: uploaded green files, the gate drill, slow-motion replay, carpet validation screen. **Build 42 adds:** sim-style glass panels on the TV, the camera gliding to the next putt instead of cutting, 2–3 greenside bunkers just past the out-of-bounds line and a ring of low-poly 3D trees around each green (placed from the green's seed, so saved courses look the same every time), course sound and the read trainer (below). **Build 64 (owner, after GSPro screenshots: "good looking graphics if they're doable"):** realistic scenery, all drawn in code (`ProcGen`, cached on disk after the first launch): a sky with clouds and fog into the horizon haze, rolling rough out to about 105 m, crossed-card trees in groups, patches of long fescue, a painted tree line at 110 m and hazy hills at 250 m, sand-textured bunkers, and a less saturated turf palette. Cheap on purpose: one mesh each for ground, trees and fescue, alpha-tested, no shadows from scenery. "Simple graphics (next launch)" in the Play panel brings back the build 63 look if the Mac can't keep up. Wind in grass and leaves is not built. **Build 68 (owner's EXRs):** each setting is a Poly Haven HDRI (CC0), exposed from the EXR and saved as a 2K JPEG in App/Skies, turned so its sun sits where the sun light comes from. Full panoramas are the backdrop themselves (their hills, trees and fields above the horizon; the rough's far edge rises to eye height so the photo's near ground never shows; no painted trees or tree line): Ridge `golden_gate_hills`, Hollow `spaichingen_hill`, Meadow `autumn_hill_view`, practice green, games and menus `je_gray_02` (park). Sky-only photos (`syferfontein_1d_clear_puresky`, `evening_road_01_puresky`, `qwantani_dusk_2_puresky`) keep the painted trees, the park tree line (sky keyed out) and hills; other generated courses pick any of the seven by seed. Fescue is the owner's cutout (App/Skies/fescue.png). `meadow_2` arrived truncated. 2K panoramas look soft on a 1080p TV (about 5 px a degree); 4K or 8K versions would be sharper. **Build 69 (owner's ambientCG sets, CC0):** the green and collar are Grass005 (toned down, tiled every 0.5 m so it reads as putting length, with its normal map), the rough is Grass004 (1.6 m tile) both on the rolling ground and on the terrain around the green, where a shader blends it in by a rough mask sampled at world position so the two meet without a seam. Meadow's setting is the overcast parkland `DayEnvironmentHDRI043` (soft sun, more sky light); `autumn_hill_view` moves to the pool for other courses. Fescue cutout lightened. **Build 70 (owner's flagstick photo):** the flagstick is modelled on it: varnished wooden stick with brass ferrules, black tip into the cup and a thin black rod at the top, a two-tier pennant (yellow over black, no club crest: that's another club's mark; build 72 uses the photo's own cloth, crest painted out, and its wood grain) that flutters in the vertex shader and swings with gusts. The wind blows a fixed way per green (from its seed). It only moves the flag: on a putting green wind has no measurable effect on the ball, so the physics ignores it. **Build 71 (owner: "greens don't usually have mowing stripes, that's fairways"):** no stripes on the green, just a faint broad mottle so the turf's tiling doesn't show. **Build 72 (owner's second flag photo):** two flag designs, both cut from the owner's photos with the club crest and lettering painted out: the yellow-over-black pennant on a dark stick with brass ferrules (Ridge, Meadow) and a white flag with a black hem and sleeve on a lighter stick with black ferrules (Hollow, practice green, games); generated courses pick one by seed. **Build 73:** the flag always flies across the golfer's line of sight (which side and up to about 17° off square from the green's seed), so its face shows instead of blowing at the camera. **Build 76 (owner: the haze lessens the pictures):** every sky and panorama is exposed again from its EXR with a filmic (ACES) curve, a little more saturation, local contrast and a light sharpen, in place of the flat curve that looked washed out; and the distance fog is lighter (panoramas 60–1100 m, painted skies 55–900 m, was 45–650 m): kept, but only a touch, since a photo carries its own atmosphere. **Build 79 (owner: logistics):** (1) Quit: a round or game can be left without finishing (Q, the toolbar's QUIT, or Q on the menu's Play / Games card), after a "Quit this round?" check (Return quits, Esc keeps playing). A quit round or game is deleted as if never played: its round or game file, and its putts in the session files, so no score, putts or stats count. (2) Players are set up on the TV: the Stats screen has Add player, Rename and Remove (N and E on the keyboard), and N on the games setup screen adds one; the name is typed on the TV. (3) The Mac window opens on a big "Launch app" button at the top, which opens the green on the TV and the live camera and stats window together; calibration, Mat setup and the camera checks stay below it. **Build 80 (owner: Sundown hole 2 sat on "Put a ball down for the next hole" with a ball down):** a finished hole now also moves on from a once-a-second check (hole done, ball ready, nothing open), not only at the moment the tracker reports a ball; the roll animation's end has a watchdog (it reports done at most 1.5 s after the roll's length, even if SceneKit's action never calls back); and the TV logs what it does and why to Shots/tv-log.txt for debugging. **Build 81 (owner's Dec 18 bundles: "issues with faster/firmer putts and accurate translation to the sim"):** putts the tracker lost a few frames after impact (at the printed 3 and 4 ft marks) were read with a straight line whose skid speed was taken as the roll, so they showed about 30 % too much speed and rolled 1.6–1.8× too far in the sim. Short tracks now fit the skid-then-roll shape the long putts show (TRACKING.md §7), within about 2 % of the whole-track numbers on 156 test cuts, and the tracker waits 0.2 s before giving up on a lost ball. **Build 82 (owner's new blade, a Ping Anser PLD: "add the putt calibration back in... select which putter... assign a putter to a player"):** putters on the TV's Stats screen: each player has one (P = next, Add, Rename), named in every putt's session record (`putter` column) and shot bundle. The camera measures the ball, not the putter, so a putt it follows well doesn't depend on the putter at all; what does is the launch it can't see on putts that skid through the whole view or are lost early. Each putter learns its own (`Putter.profile`: roll speed ÷ skid speed and skid deceleration, medians of its putts where both skid and roll were seen, weighted toward the first putter's 0.70 and 3.65 m/s² until it has about 6) and the fit uses the playing putter's. **Putter check** (C on Stats): putt on the mat and type where the ball stopped; the TV shows the camera's predicted stop next to the tape, the mat's speed as this putter reads it, and, once two putters have 5 readings each, whether the camera reads them alike (the mat is the same, so a different mat speed means the camera reads one putter's ball speed wrong). **Build 84 (owner: "you can't add more than one player on 18 hole rounds"):** up to four players in a round (`RoundGroup`), picked on course select (click a seat or press 1–4: saved players, Guest, or empty). Order of play (**changed in build 87**, owner: "furthest ball after the first putt"): on each hole everyone hits his first putt from the start in honors order (lowest score on the last hole first, like the tee box; a tie keeps the previous order, so the earlier honors-holder stays ahead), then the ball farthest from the cup putts next, whoever's it is, until all have holed out or picked up. The others' balls lie on the green where they stopped; they are only drawn, the ball in play doesn't hit them. **Build 88 (owner: "create a course based on Texas Star"):** a fifth course, Texas Star (App/Courses/5-texas-star.json, coursegen seed 27 with `--bands`). It follows the real course's card (par 71: 4-4-3-4-4-4-5-3-4, 5-4-4-4-3-4-3-4-5): its par 3s leave long first putts (28–55 ft, long irons in), its par 4s 12–32 ft and its par 5s 6–16 ft (wedge in), so holes 8 and 14 (54 and 52 ft) are the putting par 3s; par 38, 431 ft of first putts. The greens are generated: no published survey of Texas Star's greens was found, so their shapes and slopes are not the real ones. Setting: the clear sky with painted trees and hills, yellow-over-black pennant. Each has his own card, putter (the camera fits with the putter of the player who's up), session file and saved round; a guest's putts and round aren't saved. Pick up ends only that player's hole. The scorecard after each hole has a row per player, the hole badge names who's up and a line under it shows everyone's score.

**Owner feedback on build 44 (Dec 16 2026):** keep the moving dashes (build 44's static arrows are out): the dash speed shows how hard it breaks, so each steepness band now flows at its own speed (0.16 m/s at 0.5 % up to 0.70 m/s at 5 %). The scorecard pops up after every hole (holed, gimme or picked up), not only at the end; its look will follow the owner's design references. A gimme reads as the score it makes, e.g. "Bogey (gimme)", not "Picked up". Mat setup warns when the solved camera height jumps more than 15 % from the last setup (a zoomed Continuity Camera picture would make every distance wrong; quitting and reopening the app fixed it).

**TV design overhaul (owner's references, Dec 16 2026; see docs/DESIGN.md):**
- The TV opens on a main menu: Play, Practice, Read and Setup. Setup re-sets the mat marks: it closes the putt test camera, opens Mat setup, then reopens.
- Course select, the in-play layout, the scorecard after every hole with its own Statistics tab, and a numbers screen, all after the owner's references.
- Strokes gained shows only on the Statistics tab, never on the end-of-round scorecard.
- Everything on the TV is clickable as well as keyed.
- Random courses now keep the greens they build, so starting and playing a hole doesn't build each green twice.

### 2. 18 holes, random spots (Phase 2)

- A course is 18 greens. Each hole places the ball at a random spot within a distance band (e.g. 8–45 ft, configurable).
- Hole out in as few strokes as possible. Scorecard vs. "par 2" per hole.
- After a putt stops, the next putt starts from where the ball stopped, with the aim reset toward the cup.
- Green reading aids: the slope grid (see Look on the TV), toggleable. Off = honest practice.
- **Camera follows the ball (owner, after build 52):** 0.6 s after the strike the TV camera slides along with the rolling ball (same angle, eased in) and stays where the roll ends; the next lie glides it back behind the ball.
- **Grid look changed after build 47 (owner, GSPro reference):** thin red grid lines squared to the aim line, small white dots inside the lines (narrower than the line, like beads in it, 12 cm apart; owner after build 52: not circles wider than the line). Each 1 m piece of line carries dots sliding toward its low end; their speed is the slope along that line (still dots = flat). Dots on the lines across the putt show the break, dots on the lines along it show up/downhill. Replaces the colored dashes in the squares.
- **Build 47 (Dec 16 2026):** the aim marker is a pole at the aim point carrying the distance card (no aim line or ring, flag stays in the cup); the slope grid is squared to the ball → aim line and turns with the aim; the round's stimp is set on course select (−/+); Statistics adds putts made, distance made, longest make.
- **Owner, Dec 16 2026 (next build):**
  - **Goal is fewest putts and as few 3-putts as possible.** Keep par, but realistic for a mid-high handicapper: par 2, and par 3 when the first putt is 50 ft or longer. First putts range up to about 70 ft so long lags come up.
  - **Gimme circle:** a ring around the cup, radius set from 1 to 10 ft (0 = off). A putt that stops inside it is holed with one more stroke, as if the putt were picked up.
  - **Click to aim:** clicking a spot on the green on the TV picture puts the aim marker there (the arrow keys still nudge it).
  - **Strokes gained at the end of a round:** each putt scores (expected putts from where it started) − (expected putts from where it finished) − 1, using a published putting baseline by distance (PGA Tour by default, from Mark Broadie's *Every Shot Counts* tables; the baseline is shown on screen and kept in code with its source). Round summary: total putts, strokes gained putting, 1-putts, 3-putts, first-putt leave (lag) and make % by distance band (0–5, 5–10, 10–20, 20–40, 40+ ft), saved with the session.
- **Saved courses (owner, Dec 16 2026, build 39):** the app ships fixed 18-hole courses with their greens stored in them (`App/Courses/*.json`, written by `swift run -c release coursegen --seed N --name NAME --out FILE`; `--survey` lists seeds to pick from). Same holes every time, load instantly, and every hole is rendered by CI (player view and from above) so the look is checked before the owner installs. Shipped: Ridge (seed 4, par 39), Hollow (seed 13, par 38), Meadow (seed 22, par 38), Sundown (seed 42, par 39; build 73, the owner's `lenong_2` HDRI: golden-hour bushveld, white flag; the usual eye-height rim hid that photo's trees and hills, so from build 76 the green sits on a hilltop: the rolling ground, with smaller mounds, falls 4.5 m away toward its edge and the bushveld shows below the horizon). "New random course" still generates one. Green speed is the stimp set in the drill.
- Courses come from:
  - The procedural generator (Phase 2)
  - JSON files the owner uploads (Phase 2, format in `PHYSICS.md`)
  - A green editor (Phase 5)
- Real course green contours aren't publicly available in general, so uploaded courses will be generated or hand-made.

### 3. Mini golf (Phase 4)

- 2D holes with walls, bumpers, ramps (height map), and later moving obstacles.
- Bank shots use wall physics in `PHYSICS.md`.
- Holes defined in JSON. Ships with a 9-hole starter course.

### 4. Read trainer (Phase 2)

The owner wants to read putts the way good sim players do: take the distance and the elevation the sim shows, turn them into a **feel distance** ("22 ft, 4 in up: plays like 26"), pick the aim, then putt that feel distance on the flat mat. On a sim the stroke is always a flat putt, so the read is the conversion. This trains that conversion until it's automatic.

- **The rule (from energy, exact for this app's physics):** feel distance = path length + (5/7)·g·Δh / a_r, where Δh is the rise from ball to hole and a_r the green's rolling resistance. It doesn't depend on where along the putt the slope is. Per inch of rise that's about 1.28 × stimp inches: stimp 10 → 1 in up plays about 1 ft 1 in longer; stimp 12 → about 1 ft 3 in. Downhill subtracts the same. Break lengthens the path a little. Unit tests check the rule against `RollSimulator`.
- **Finish past the hole:** a setting (default 1 ft) added to the feel distance, so "feel" means the putt you'd actually hit.
- **Other sims:** each sim has its own roll model. A "match my sim" step lets the owner enter a few known putts from the sim he plays (distance, elevation, the feel that worked) and fits that sim's number per inch, so the trainer teaches his sim's conversion, not only ours.
- **Read quiz (no putter, fast reps):** the TV shows a putt like a sim does: distance and "X in up/down", slope grid optional. The owner types or picks a feel distance and an aim (cups or inches left/right). The app shows the right answer, his error, and a running average. Levels: straight up/downhill → single break → double breakers → mixed stimps.
- **Read and putt:** same read, then he putts his feel number on the mat and the app plays it on the green. The shot card splits the miss into **read error** (his feel number vs. the right one) and **stroke error** (his putt vs. his feel number), so he knows which one to work on.
- **Stats:** read error by distance band and by slope, trend over sessions.
- Phase 1's distance drill already trains the other half: putting a called flat distance on demand.
- **Built (build 42): "Read" mode on the TV.** Random putts 6–35 ft on the saved courses' greens at the chosen stimp. The TV shows distance, inches up or down and stimp; the golfer dials a feel distance (↑/↓, 1 ft steps, starting at the straight distance) and an aim (←/→ half a cup, A = at the hole, or click the green). Return checks the read: the TV shows the right read ("plays like 27 ft · aim 3 in left (1 cup)"), his read error and aim error, and rolls the right read so he sees the line. Or he putts it on the mat on his aim: the TV plays his putt and the card adds his stroke (how far it rolls on flat at this stimp) and his stroke error vs his own feel number. Running averages top right (feel error, aim error, read-long/short bias, stroke error). Every read goes to "<session> reads.json/.csv". The right read comes from `ReadSolver`: the start line and speed that roll over the middle of the cup and would stop 1 ft past it (cup covered), found by bisection on trial rolls with the app's own physics; feel = that speed's flat roll distance. Tests check it against the energy rule on planes, that the read holes on generated greens, and that it stops a foot past with the cup covered. Not yet: levels (straight → single break → double breakers), "match my sim", stats by band across sessions.

### 5. Putting games (after Phase 2; list to come from the owner's research)

Classic practice games as modes, scored and saved like the drills. Candidates so far: **drawback** (a missed putt is pulled back a putter length from where it stopped before the next stroke), **21**-style points games, distance ladders. The shot state machine and "next putt from where the ball stopped" (18 holes) are the seams these build on. Each game gets its rules written here before it's built.

**Built (owner, Dec 16–17 2026): Games card on the TV menu.** Setup screen: pick the game, who's in each seat (saved players or Guest; a guest's putts aren't saved), the distance and the game's options; ↑/↓ line, ←/→ change, Return on Start. Every game is played on the TV's green with the same aim marker, click-to-aim and mulligan. Rules live in `PuttCore/Game/PartyGames.swift` with tests; results are saved per player (`Players/<id>/Games/*.json`, `GameRecord`), so head-to-head records can be shown later.
- **Circles (1 player):** 10, 15, 20, 25, 30 ft, three putts each, rings drawn at 1, 3 and 5 ft. Holed 5 points, inside 1 ft 3, inside 3 ft 2, inside 5 ft 1 (best 75). Strokes gained per putt on the PGA Tour baseline; the putts go in the player's session like any other.
- **Around the World (1 player):** a round sloped green (1.5–2.5 % tilt plus bumps, 1–3 % at the cup), six balls in a circle round the hole at 5, 10, 15 and 20 ft, the first one straight downhill. Hole all six to move out a ring; a miss restarts the ring (option: back to the start). Start ring 5–20 ft. Score = putts taken.
- **Tic-tac-toe (2 players):** 3×3 squares (2 ft, settable 1–3 ft), nearest edge at the distance (10–30 ft, 5 ft steps). A ball that stops in an open square marks it; anywhere else, or a taken square, marks nothing. Three in a row wins; a full board is a draw.
- **Cup pong (2 players):** a 10-cup rack (4-3-2-1, cups 1 ft apart center to center, triangle pointing at the golfer) with its front cup at the distance. Only a holed putt counts. Two putts a turn; hole both and you get both balls back. Clearing the rack gives the other player a rebuttal (keep holing until a miss); if they clear yours too, overtime on 3 cups each. Spacing from simulated make rates with a realistic stroke (1.5° start line, 12 % pace): the rack at 10 ft is made about 46 % of the time, at 20 ft 36 %, at 30 ft 28 %; a lone cup at 10 ft about 28 % (with lip-outs, Dec 17 2026; before them 56 % and 38 %). **Build 62 bug, fixed:** a holed putt took the wrong cup off once any cup was gone (the roll numbers the standing cups, the rack numbers all ten), ending in "Already gone: no cup".
- **Darts (1–4 players):** a dartboard on the green, 20 ft across with the bull at 20 ft, so it runs from 10 to 30 ft (owner, Dec 17 2026: fixed, no distance setting). Standard layout and numbers (20 at the top, away from the golfer); real-board proportions except the treble (5.5–6.5 ft from the bull) and double (9–10 ft) bands, 1 ft wide instead of a scaled 6 in so a putt can stop in one; outer bull 25 within 1 ft. The bull is a real cup: holing it scores 50. 301 or 501, three putts a turn, bust returns the turn's score, optional double-out.
- **Land Grab (2 players, named by Claude, rename freely):** a 2×5 grid of 2 ft squares, nearest edge at the distance. Players pick five squares each in turns (or deal them at random). Then they alternate putts: a ball that stops in an opponent's square sharing an edge with one of yours steals it, and any opponent square left with all its neighbors yours flips too. A square just stolen can't be stolen back on the next putt. Own all ten to win, else most squares after ten putts each.

**Mulligan (owner, Dec 17 2026): Cmd+M** takes back the last putt when the tracker misread it: the round, drill, game and stats go back to before it, and it can be putted again. The misread is **still saved** for diagnosis: its session record and read are flagged `mulligan: true` (and the CSVs gain a `mulligan` column), and its shot bundle is kept with `mulligan: true`. Stats skip mulligan putts.

## Carpet validation mode (Phase 1, required)

This is how we prove the numbers are right.

1. Set the sim surface to "carpet."
2. Golfer hits 10 putts of different lengths and measures where each ball actually stopped (tape measure from the ball's start spot), entering each distance.
3. The app fits the carpet's rolling resistance from those putts (see `PHYSICS.md`), then the golfer hits 20 more putts and enters their real stop distances.
4. The app compares predicted vs. real stop distance and reports median and worst error.
5. Pass = median error under 6% of putt length. If it fails, the report shows whether the error looks like a speed bias (consistent long/short), noise (scatter), or direction (lateral miss).

**Scope:** this proves the app predicts *carpet* roll. Converting a carpet launch speed to green distance assumes the ball skids the same way on carpet as on grass, which carpet validation can't check. Green results are labeled "unvalidated" until the practice-green check below passes.

Recommended gold-standard check: take the rig to a practice green with a known stimp and repeat the test.

## Phases

- **Phase 0, setup and truth tools:** `PuttCore` package (Linux-tested), GitHub Actions macOS build + `install.sh`, OpenCV bridge, `FrameSource` for files and live camera, in-app lens calibration, marker detection, mat pose, test screen with overlay and fps readout, synthetic fixture generator.
- **Phase 1, ball tracking + distance drill:** ball detection, sub-pixel center, trajectory fit, confidence gating, shot state machine, flat-green physics, distance drill, carpet validation mode, session storage.
- **Phase 2, greens + 18 holes:** slope physics, cup capture, green format, procedural generator, 18-hole mode, scorecard, green reading overlay, read trainer.
- **Phase 3 starts with build 48 (owner, Dec 16 2026):** Phase 2's game logic is working; design passes stop and the structural work moves on: putter tracking (TRACKING.md §8) and the TV replay overlay.
- **Phase 3, putter metrics:** putter marker tracking, tempo, path, estimated face angle, stroke stats.
- **Phase 4, mini golf:** walls, bumpers, ramps, starter course.
- **Phase 5, polish:** green editor, course import/export, nicer visuals, sound. **Sound (owner, Dec 16 2026):** wanted. Ambient course sound (birds), the ball dropping and rattling in the cup, and other course sounds that fit (putter strike, a near-miss lip-out, the ball rolling). Our own or license-free recordings, a volume control and a mute key. Seams: the drill already knows when the ball is holed, lips out or stops. **Built (build 42, moved up into Phase 2 at the owner's request):** all sound is synthesized in the app (`App/Audio/SoundBoard.swift`), nothing recorded or licensed: putter strike (louder for faster putts), a low roll that fades with the ball's speed, a thunk and rattle when the ball drops, a soft breeze loop and random bird chirps panned left and right. M or the "Sound" toggle mutes; a slider sets the volume; both are remembered. Not yet: lip-out sound (the physics doesn't report lip-outs yet). **Changed after build 47 (owner):** putter-strike sound removed; the cup sound redone as a real drop (a hot putt clacks the back of the liner, the ball falls ~10 cm and bounces with shrinking gaps into a rattle, wall ticks, a short settle), replacing the low "plunk". The owner rejected the synthesized drops; the cup sound is now his chosen recording (`App/Audio/cup-rattle.wav`, mono, trimmed to the drop and rattle). The putter strike is back as recordings too: eight hits cut from the clip he chose (`App/Audio/putt-1…8.wav`), one picked at random per putt (never the same twice in a row), louder for faster putts.
- **Phase 6, iPhone tracker (on hold):** iPhone app reusing `PuttCore` at 240fps, sending shots to the Mac over Bonjour. Blocked for now: installing a custom app on an iPhone without Xcode needs a third-party sideloading tool, which may not run on the owner's macOS. Revisit later. Until then, a faster USB camera is the frame rate upgrade.

## Out of scope for now

Full swing, ball flight, App Store distribution, multiplayer, accounts, cloud sync.
