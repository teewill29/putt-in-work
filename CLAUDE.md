# CLAUDE.md

The app is called **Putt In Work**. Bundle: `Putt In Work.app`. Code identifiers and the zip use `PuttInWork` (no spaces).

Read this, then `SPEC.md`, `TRACKING.md` and `PHYSICS.md` before writing code. If something in those docs is wrong or can't work on the owner's macOS version, say so and propose a fix. Don't silently work around it.

## What this is

A native macOS app that turns an overhead camera into a putting launch monitor and simulator. The owner wants to **actually get better at putting**, so measurement accuracy is the top priority. A pretty sim with wrong numbers is a failure. An ugly sim with proven numbers is a success.

It runs only on the owner's own Mac. No App Store, no notarization, no paid developer account.

## Hard constraints

- **The owner cannot install or run Xcode,** and his Mac can't be updated past its current macOS version. Nothing in the workflow may require Xcode, Homebrew or a compiler on his Mac.
- **All app builds happen in GitHub Actions** on GitHub's macOS runners. He downloads the built app from the workflow run (or a GitHub Release) and installs it with a script.
- **Deployment target = his macOS version: macOS 13.0** (his Mac: 2017 13" MacBook Pro, Intel dual-core i5, Iris Plus 650, macOS 13.7.1 Ventura). Only use APIs available on macOS 13. Check every framework choice against it.
- **Intel only.** Build `x86_64`, not universal. GitHub's macOS runners are Apple Silicon, so CI cross-compiles. Anything CI must *run* (smoke tests) builds for the runner's native arch.
- **Slow CPU.** Two cores. Live tracking works on a luma crop of the tracking zone, never full frames. File analysis may run slower than real time.
- **You work in Claude Code on the web** (a Linux environment). You can't run the Mac app. Pure Swift logic and tests run here. Everything Apple-specific is verified by the CI build and by the owner testing at home.

This is the same process the owner already uses to build his Logic plugins.

## Stack

- **Swift.** Control window in SwiftUI (macOS 13 has what we need). TV window is an AppKit `NSWindow` hosting the SceneKit view, so it can go fullscreen on a chosen display.
- **Core logic in a Swift package** (`PuttCore`) that imports only Foundation: vision math, calibration math, physics, greens, game rules. It must build and pass `swift test` **on Linux**, so tests run in your environment without spending macOS CI minutes.
- **App target** (generated with XcodeGen in CI from `project.yml`): camera, file reading, OpenCV bridge, rendering, windows.
- **Camera:** AVFoundation `AVCaptureSession` + `AVCaptureVideoDataOutput`. Pick the device format with the highest frame rate at ≥ 1080p. Timestamps come from each `CMSampleBuffer`'s presentation time.
- **Recorded files:** `AVAssetReader` reads every frame of a recorded clip with its exact presentation time.
- **OpenCV 4.11.0**, minimal static build (core, imgproc, calib3d, features2d, flann, objdetect) from `scripts/build-opencv.sh`. The `OpenCV` workflow builds it once for macOS 13 x86_64 and publishes it as the `opencv-4.11.0-r1` release asset; app builds download it into `vendor/opencv`. Bump the release tag (in both workflows) when the build script changes. Used for ArUco markers, lens calibration (`cv::fisheye` and the standard model), `solvePnP`, sub-pixel corners.
- **Rendering: SceneKit.** It works on older macOS versions. Keep rendering behind a protocol so it can be swapped later.
- **Windows:** a fullscreen **TV window** on the external display (the sim) and a **control window** on the Mac's screen (setup, test screen, settings).
- **Storage:** SQLite (GRDB) or JSON files. CSV export for sessions.

## Layout

```
project.yml
.github/workflows/build.yml
scripts/install.sh       # runs on the owner's Mac
App/                     # app target: windows, screens, capture, rendering
  Capture/               # live camera + file reader -> Frame { pixelBuffer, timestampSec }
  Render/                # SceneKit scene
  UI/
Bridge/
  Core/                  # plain C++ over OpenCV (Linux-testable)
  ObjC/                  # Objective-C++ wrapper = the PuttBridge static framework Swift imports
  Tests/                 # XCTest smoke tests (CI runs them x86_64 under Rosetta)
  LinuxSmoke/            # C++ smoke test of Core on Linux (CI job bridge-core-linux)
Packages/PuttCore/       # Foundation-only, Linux-testable
  Sources/PuttCore/
    Vision/              # detection, circle fit, trajectory fit, putter tracking
    Calibration/         # lens model, marker layout solver, pose, parallax
    Physics/             # roll, slope, cup, walls
    Greens/              # format, procedural generator, loaders
    Game/                # drill, 18 holes, mini golf, scoring, shot state machine
    Sources/PuttFixtures/  # synthetic clip renderer; shares NO code with PuttCore on purpose
    Sources/fixturegen/    # CLI: swift run -c release fixturegen --out DIR ... (PGM frames + truth.json)
  Tests/PuttCoreTests/
  Tests/PuttFixturesTests/
fixtures/                # real clips with expected results (synthetic ones are generated, not committed)
```

## Build, release and install

**CI (`build.yml`):** Linux tests run on every push that touches code. The macOS build runs on `main`, on tags, and on other branches only when the head commit message contains `[mac]`. Use `[mac]` only when the owner needs a new build to test.

1. Run `swift test` for `PuttCore` on Linux (cheap). Stop if it fails.
2. On a macOS runner: install XcodeGen, generate the project, build Release with `MACOSX_DEPLOYMENT_TARGET` set to his version and a universal binary unless his Mac's chip is known.
3. Ad-hoc sign (`codesign --force --deep -s -`). Info.plist needs `NSCameraUsageDescription`.
4. Zip `Putt In Work.app` and upload it as a workflow artifact. On version tags, attach it to a GitHub Release too.
5. Cache OpenCV and SwiftPM builds so macOS runs stay short. macOS minutes are expensive on private repos. Only run the macOS job when app code or `PuttCore` changed.

**`scripts/install.sh` (owner runs it on his Mac):**
1. Take the downloaded zip (or fetch the latest release with `curl` if the repo is public).
2. Unzip, remove the quarantine flag (`xattr -cr "Putt In Work.app"`) so Gatekeeper doesn't block an unsigned app.
3. Replace `/Applications/Putt In Work.app` and launch it.

macOS ties camera permission to the app's signature, so the camera prompt may come back after each new build. That's expected. Click Allow.

## Rules

1. **Units.** Everything internal is SI: meters, seconds, radians. Convert to feet/inches/degrees only in the UI. Name variables with units when it's not obvious (`speedMps`, `angleRad`).
2. **Never assume frame spacing.** Always use real per-frame timestamps. Log dropped frames (`didDrop` delegate) and show the real delivered fps in the test screen.
3. **Every measurement has a confidence.** Shot results carry a fit residual and point count. Below threshold, the shot is rejected with a clear "re-hit" message instead of showing a bad number.
4. **`PuttCore` is pure, Foundation-only and tested on Linux.** No Apple-only frameworks, no UI, no globals. Every function that produces a number the golfer sees has unit tests.
5. **Synthetic fixtures first.** Write a generator that renders fake overhead frames (ball of known size moving at known speed and direction, with motion blur, noise, lens distortion and a putter-shaped occluder). The tracker must hit the accuracy targets in `SPEC.md` on these before real footage is used. The fixture generator and tracker accuracy tests run on Linux.
6. **Vision off the main thread.** Capture and analysis run on their own queues. The TV window never stutters because of tracking.
7. **Build a debug export.** The app can save a "shot bundle" (raw tracked points, timestamps, calibration, result) to a folder. The owner sends these back so you can debug real shots from your Linux environment.
8. **Stay in the current phase.** Phases are in `SPEC.md`. Don't build later-phase features early. Do leave clean seams for them.
9. **Readable on a TV from 8 ft.** Big type, high contrast, results visible at a glance. The golfer is standing with a putter, not at the keyboard.
10. **Hands-free first.** Shots are detected automatically. Every common action maps to a key so a presentation clicker works (Page Up / Page Down / B / Return).
11. **Small commits** with clear messages. Update `SPEC.md` when a decision changes.
12. **Stop and ask** when a step needs real hardware testing (camera setup, calibration, real putts). Tell the owner exactly what to install, record or measure, and what to send back.

## Definition of done for a feature

- `swift test` passes on Linux, including accuracy tests against fixtures where relevant.
- The CI build is green and produces an installable app.
- The owner has confirmed it works on his Mac with output on the TV.
- Any number shown to the golfer has been checked against a known value.
