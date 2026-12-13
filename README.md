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

- **Camera:** GoPro HERO (borrowed). Two ways to use it:
  - **Recorded:** shoot 2.7K at 60fps to the SD card, then drop the file into the app. This is the most accurate mode and the one used to validate the tracker.
  - **Live:** not via GoPro (its webcam mode needs a paid app). Use the iPhone as a Continuity Camera (1080p60), wired over USB-C if possible, with Center Stage off.
  - Any other camera the Mac sees also works live. A 60–120fps global-shutter USB camera is the planned upgrade.
- **Mount:** camera pointing straight down, about 3–4 ft above the carpet, centered over the hitting area. Use a boom arm, light stand or clamp on furniture. It must not move during a session.
- **Surface:** low-pile carpet or a putting mat. If the carpet is light or patterned, put a dark solid strip (felt, matte vinyl) under the 2 ft tracking zone.
- **Markers:** 4 printed ArUco markers taped at the corners of the tracking zone (the app generates them). Measure their spacing with a tape measure.
- **Light:** bright, even light over the mat. An LED panel or work light helps a lot. Avoid hard shadows and glare.
- **Backstop:** cushion or towel 4–6 ft out so the ball stops.
- **Display:** Mac with HDMI to the TV. The sim goes fullscreen on the TV, the controls stay on the Mac screen.
- **Optional:** a wireless presentation clicker for hands-free controls (it acts as a keyboard).

## GoPro settings

- Resolution/frame rate: **2.7K60** for recorded sessions.
- Lens: **Linear** if the camera offers it. If it only has Wide, lens calibration handles the fisheye.
- Stabilization: **off**. Stabilization crops and warps each frame, which breaks calibration.
