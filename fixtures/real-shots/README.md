# Real shot bundles

Shot bundles the app saved on the owner's mat (raw tracked points, timestamps, calibration, result). `testRealPuttsFit` refits them with today's `ShotFit`.

- `2026-12-16/`: build 30, 1080p at 60 fps, camera about 2.1 m up, ball starting on the 2 ft mark. Shots 3–6 and 9 are normal putts, 7, 8 and 10 hard ones that build 30 rejected as "timing uneven". All show a skid (about 3 m/s² for 0.12–0.25 s) before the roll.
- `2026-12-16-build31/`: build 31, same setup, with tape readings (`measuredRestDistanceM`, address center to rest center) on shots 4 and 7–15. Shots 2 and 3 are real putts lost after 2 frames, 5 and 6 nudges at address. Test `testRealPuttsTapeBuild31`.
