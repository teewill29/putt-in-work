# Real shot bundles

Shot bundles the app saved on the owner's mat (raw tracked points, timestamps, calibration, result). `testRealPuttsFit` refits them with today's `ShotFit`.

- `2026-12-16/`: build 30, 1080p at 60 fps, camera about 2.1 m up, ball starting on the 2 ft mark. Shots 3–6 and 9 are normal putts, 7, 8 and 10 hard ones that build 30 rejected as "timing uneven". All show a skid (about 3 m/s² for 0.12–0.25 s) before the roll.
- `2026-12-16-build31/`: build 31, same setup, with tape readings (`measuredRestDistanceM`, address center to rest center) on shots 4 and 7–15. Shots 2 and 3 are real putts lost after 2 frames, 5 and 6 nudges at address. Test `testRealPuttsTapeBuild31`.
- `2026-12-16-build32/`: build 32, mat set up again (reprojection 0.26 px), tape on shots 1–4 and 6–8. Shot 5 is the ball being moved behind the spot with the putter (rolled 12 cm, recorded as a putt). Roll-out vs tape with a = 0.25 m/s²: shots 1, 6, 7 within 2.2 %; shots 2, 3, 4, 8 (the ones with the longest seen skid, 0.14–0.31 s) 7–15 % short.
- `2026-12-16-build34/`: build 34, first distance-drill session on the TV (mat set up again, reprojection 0.47 px). No tape. Shots 2–5 are firm putts (launch 4.8–6.1 mph) that leave the picture after 0.4–0.6 s; shot 5's fitted roll deceleration (0.08 m/s²) is low because only 19 points remained after the skid.
- `2026-12-16-build52-false-putts/`: build 52, mat set up with three marks (reprojection 0.50 px). Both are false putts: the ball wasn't touched, but a bright blob about 40 % bigger than the ball (the putter while lining up) moved its center about 2 cm toward the hole over 4–5 frames and then sat still. Build 52's nudge rule only applied under 4 frames. Test `testFalsePuttsAreNudges`.
