# Putt In Work

A native macOS putting practice simulator. A camera mounted overhead watches a real golf ball on a carpet or mat. The app measures ball speed and start direction (and later putter tempo and path), then simulates the putt on a virtual green and shows the result on a TV.

Built with Claude Code on the web. GitHub Actions builds the Mac app, so nothing needs Xcode on my Mac. Runs only on my Mac. No App Store, no paid developer account.

## Docs

| File | What it's for |
|---|---|
| `CLAUDE.md` | Rules, stack and conventions for Claude Code. Read every session. |
| `SPEC.md` | Product spec: modes, features, phases, accuracy targets. |
| `TRACKING.md` | Camera, calibration and ball/putter tracking pipeline. |
| `PHYSICS.md` | Ball roll, slope, cup capture and wall physics. |
| `KICKOFF.md` | The first prompt to paste into Claude Code. |

## How builds work

1. Claude Code (web) pushes code to this repo.
2. GitHub Actions runs the tests, builds `Putt In Work.app` on a GitHub Mac, and uploads it as a zip.
3. On my Mac: open the latest green run in the Actions tab, download the `PuttInWork-buildN` artifact at the bottom (it includes `install.sh`), then run:

```
bash ~/Downloads/PuttInWork-buildN/install.sh
```

With no argument it picks the newest `PuttInWork*` download in `~/Downloads`. To pick one, pass its path: `bash scripts/install.sh ~/Downloads/PuttInWork-build12.zip`. It unzips it, clears the "downloaded from the internet" block, replaces the copy in `/Applications` and launches it. The camera permission prompt may show up again after each new build. Click Allow.

**Build minutes:** macOS builds burn through GitHub's free allowance fast on a private repo. Public repos build free.

## Hardware (v1)

- **Camera:** iPhone 15 as a Continuity Camera (1920×1080 at up to 60 fps), wired over USB-C, Center Stage off, phone locked and still in landscape with the long side of the picture along the target line. Any camera the Mac sees also works. A 60–120fps global-shutter USB camera is the planned upgrade. (The borrowed GoPro is shelved: its webcam mode needs a paid app.)
  - Recorded clips: the app can analyze any video file frame by frame (Analyze video file…). Which iPhone recording mode to use for review sessions is still open.
- **Mount:** camera pointing straight down, about 4–5 ft above the floor, centered a foot or so ahead of the ball. The owner uses a desk-clamp arm reaching out over the mat. Nothing of the mount may be in the picture, and it must not move during a session.
- **Surface:** a dark putting mat. The owner's is black velvet, 11 in wide and 111.8 in long, with two printed lines and foot marks from 2 to 9 ft. A light or patterned floor needs a dark mat or blanket under the tracking zone.
- **Markers:** the mat's printed foot marks where they cross its lines (planned), measured with a tape. Until that's built, 5 tape crosses (TRACKING.md section 3).
- **Light:** bright, even light over the mat. An LED panel or work light helps a lot. Avoid hard shadows and glare.
- **Backstop:** cushion or towel 4–6 ft out so the ball stops.
- **Display:** Mac with HDMI to the TV. The sim goes fullscreen on the TV, the controls stay on the Mac screen.
- **Optional:** a wireless presentation clicker for hands-free controls (it acts as a keyboard).
