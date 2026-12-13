# KICKOFF.md

Fill in the two blanks, then paste the prompt below into Claude Code on the web with this repo connected.

- **macOS version:** Apple menu > About This Mac (e.g. "macOS 12.7.6 Monterey")
- **Chip:** same screen ("Apple M1" or "Intel")

---

Read `CLAUDE.md`, `SPEC.md`, `TRACKING.md` and `PHYSICS.md` in full before doing anything.

We're building Phase 0 and then Phase 1 of a native macOS putting simulator. Measurement accuracy is the top priority: I'm using this to get better at real putting.

**My Mac:** macOS 13.7.1 Ventura, chip Intel (dual-core i5, 2017 MacBook Pro). I can't install Xcode and can't update macOS. Builds have to happen in GitHub Actions, and I install the built app with `scripts/install.sh`, same as my Logic plugins.

**My setup:** a borrowed base-model GoPro HERO. It records 2.7K at 60fps to the SD card. Its USB webcam mode, if this model supports it, outputs 30fps. My Mac outputs over HDMI to my TV. I'm putting on carpet.

**First, before writing code:**
1. Check the docs' framework choices against my macOS version. Tell me what has to change (SwiftUI vs AppKit, OpenCV version, anything else).
2. Tell me anything else in the docs you think is wrong or risky, and what you'd do instead.
3. Give me a short Phase 0 plan as a checklist, with the points where I'll need to install a build and test at home.

**Then build Phase 0, in this order:**
1. `PuttCore` Swift package, building and testing on Linux. Flat-green roll physics + tests as the first win.
2. GitHub Actions workflow: Linux tests, then macOS build with my deployment target, ad-hoc signed, zipped artifact. Plus `scripts/install.sh`. Get a "hello world" app with a camera permission prompt onto my Mac before building anything else on the app side.
3. Synthetic fixture generator (`TRACKING.md` section 9).
4. OpenCV bridge in the app target, with a smoke test in CI that detects an ArUco marker in a generated image.
5. `FrameSource` for recorded files (`AVAssetReader`) and live camera (`AVCaptureSession`), both yielding exact timestamps. Show real fps and dropped frames.
6. Lens calibration screen (`TRACKING.md` section 2).
7. Printable marker sheet + marker detection + measured-distance solver + pose with parallax correction.
8. Two windows: a TV window that goes fullscreen on the external display, and a control window with the test screen: camera feed with overlays (markers, mat grid, detected ball), fps, px per inch, reprojection error, and the stopwatch timing check.
9. Shot bundle export (`CLAUDE.md` rule 7).

Stop after Phase 0 and give me a checklist of what to record and measure at home, and what to send back to you, so we can confirm calibration before starting Phase 1 (ball tracking + distance drill + carpet validation).

Keep macOS CI runs to a minimum. Commit as you go with clear messages.
