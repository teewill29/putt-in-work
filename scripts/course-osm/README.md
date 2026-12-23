# Real course greens from OpenStreetMap + USGS lidar

Texas Star rebuild (owner, Dec 2026). Run from a scratch folder, scripts by path.

- `fetch.py`: Overture Maps golf features (OSM greens, bunkers, tees, fairways) and the USGS 1 m DEM.
- `lidar.py`: shared loader (UTM 14N); `h1check.py K ROT OUT`: one green's elevation and slope, rotated like the owner's planning app.
- `orient.py`: every green turned so its fairway comes from the bottom; `lettermap.py`: course map with lettered greens.
- `trace.py` / `match.py`: trace a planning-app screenshot's outline and match it to an OSM green (sets hole numbers, checks scale).
- `slopemaps.py`: slope sheet for a saved course JSON.

Hole numbers (OSM has no `ref` on greens in Overture): green index (sorted north to south) 7 = hole 1, 16 = hole 2,
from the owner's screenshots (shape match 0.97). Greens 2 and 3 are practice greens.
