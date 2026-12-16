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
- Every action has a key (clicker: ←/→, ↑/↓, Return, B).

## Screens

1. **Main menu** (`main-menu.png`): full-bleed scene behind, a big section title and one-line
   subtitle top left, a row of large picture cards along the bottom. Our cards: **Play** (18 holes),
   **Practice** (distance drill and ladder), **Read** (read trainer), **Setup** (camera and mat marks:
   the owner re-clicks the marks on every launch, so Setup is a first-class card that shows whether
   today's marks are done). Card pictures are rendered from our own scenes. ←/→ picks, Return opens.
2. **Course select** (`course-select.jpg`): the hole from the air; course name big top left with
   chips; a "conditions" card (stimp, gimme, par, longest putt); a "read tip" card with a lime glow;
   pin and ball marked on the green with a dotted line and the distance; a callout card next to the
   pin (par, distance, elevation, plays like); hole capsule bottom center (‹ par | hole | putt ›);
   course pills bottom left; "Start round" bottom right. **Built (local, not pushed yet).**
3. **Replay and numbers** (`replay-numbers.png`): after a putt, a big panel: a row of headline tiles
   (value, session average, ± spread), then three diagram tiles, then the slow-motion replay of the
   camera clip with a scrubber, and buttons on the right (History, Retry, Settings, Continue with a
   countdown). Putting version: tiles for ball speed, start line, distance rolled vs. needed, leave;
   diagrams for start line vs. aim (top view), speed/roll-out, and read (feel vs. plays like); the
   replay is the overhead camera clip of the stroke.
4. **Scorecard** (pops up after every hole): references still to come.
