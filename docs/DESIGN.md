# TV design direction (owner, Dec 16 2026)

The owner wants the TV to look like a pro sim: "a lot of this just looks cheap, we'll make it look
sleeker/more pro". His reference screenshots are in `docs/design-refs/`. They are references for layout
and feel only: Putt In Work uses its own name, wordmark, colors and art, and copies no other product's
branding.

## Shared look

- Dark glass cards: near-black green-tinted gradient at ~80 % opacity, 1.5 px white hairline at ~14 %,
  corner radius ~22 px at 1080p. Big, high-contrast numbers (CLAUDE.md rule 9: readable from 8 ft).
- One accent: lime (`CourseSelectView.lime`, ≈ #C7F238) for the selected thing, the pin and primary
  actions. White for values, white at 70–75 % for labels.
- Pills and capsules for chips, pickers and the hole selector. SF Symbols for icons.
- Everything scales from 1080p (`k = height / 1080`).
- Every action has a key (clicker: ←/→, ↑/↓, Return, B, Page Up) **and is clickable with the mouse on
  the TV** (owner: "I should be able to click around and click on anything"). Clickable views use
  `.tvTap` / `.tvClickArea` (`App/Play/TVClickable.swift`), which also stops that click from aiming.

## Screens

1. **Main menu** (`main-menu.png`) — `MainMenuView`. The course from the air behind a big title
   for the highlighted card, with a row of four cards:
   - **Play** (18 holes).
   - **Practice** (drill and ladders).
   - **Read** (read trainer).
   - **Setup** (mat marks). The owner re-clicks the marks every launch, so this card shows whether
     that's done since the app opened. Clicking it closes the putt test camera, opens Mat setup
     with the saved layout, then reopens the putt test and the TV.

   The top bar has Close, our wordmark and the marks status. Keys: ←/→ and Return. Esc goes back
   to the menu; Esc on the menu closes the TV.
2. **Course select** (`course-select.jpg`) — `CourseSelectView`.
   - The hole from the air.
   - Left column: the course name, a conditions card and a read-tip card.
   - The pin and ball marked, with the distance and a callout.
   - Bottom: the hole capsule, the course pills and Start. All clickable.
3. **In play** (`in-play-hud.jpg`) — `RoundHUD`. Instead of the reference's hole map, a **slope
   heat map** of the green, turned so the putt runs up.
   - Top left: a toolbar (Menu, Card, Numbers, Replay, Grid, Sound, Pick up).
   - Left: the **last putt** in tiles: ball speed, start line, rolled, leave, long/short,
     left/right, putt length, roll speed.
   - Top center: stimp and gimme.
   - Top right: the hole badge.
   - Right: **this putt** in tiles: distance, plays like, elevation, aim, putt number.
   - A distance marker over the pin.
   - Bottom right: the heat map, with the ball, cup, aim line, this hole's putt paths, and the
     slope under the ball (up/down, L→R) underneath.
   - Bottom center: the score chip, the tracker status and clickable aim chevrons.

   Drill and read keep their old layout for now, with the same toolbar.
4. **Scorecard** (`scorecard.jpg`) — `ScorecardView`. Pops up after every hole and at the end.
   - Dark header: course, then Scorecard | Statistics tabs, then Next hole or Play again, then ✕.
   - White table: HOLE / PAR / FEET (first putt) / PUTTS, with OUT, IN and TOT columns.
   - Marks: a red circle under par (double circle for eagle), a dark square over par (double square
     for double bogey or worse), a lime dot for a gimme, PU for a pick-up.
   - Round settings strip at the bottom.
   - **Strokes gained, 3-putts and make % by distance are only on the Statistics tab** (owner: not
     on the scorecard at the end of the round). Keys: S or Page Up opens the card, then toggles
     Statistics.
5. **Numbers** (`replay-numbers.png`) — `NumbersView`, opened from the toolbar or with N.
   - Tiles: the last putt plus the session's AVG and ± spread, for ball speed, start line,
     long/short, leave, roll speed and made.
   - Three diagrams: start lines fanned from the ball, long/short per putt with a ±3 ft band, and
     where putts finished around the cup.
   - Buttons: Replay (the last roll on the green at half speed), Scorecard, Continue.
   - The camera clip replay of the stroke comes later: it needs frames kept from the putt test.

## Build 47 (owner, Dec 16 2026)

- **Aim marker, GSPro style.** No aim line from the ball and no aim circle. The aim is a thin white
  pole (7 ft) planted at the aim point with the distance card on top; it moves with the aim (click
  or ←/→). The real flag stays in the cup. With the aim on the hole the pole is hidden and the card
  sits on the flagstick.
- **Grid squared to the target line.** The slope grid is laid out along the ball → aim line and
  re-anchored on the ball, so its lines run with and across the putt; it turns when the aim moves
  (rebuilt 150 ms after the aim stops). The break dashes are cells of that grid.
- **Stimp in rounds.** −/+ on the course-select conditions card (and the Mac panel) sets the round's
  green speed before teeing off; locked once the round starts.
- **Statistics tab:** a second row of tiles: putts made, distance made (total feet holed), longest
  make, first-putt leave. More stats when the owner sends his list.
