"""Fetch Texas Star's golf features (Overture Maps, from OpenStreetMap) and USGS 1 m lidar elevation.
Writes golf_wide.parquet, dem.npy and dem_tr.txt into the current folder.
  pip install pyarrow shapely pyproj rasterio scipy matplotlib
  AWS_CA_BUNDLE=<proxy CA> python3 fetch.py   (behind the cloud session's proxy)"""
import os, numpy as np
import pyarrow.dataset as ds, pyarrow.fs as pafs, pyarrow.compute as pc, pyarrow.parquet as pq
import rasterio
from rasterio.windows import from_bounds

RELEASE = "2026-12-16.0"
fs = pafs.S3FileSystem(anonymous=True, region="us-west-2")
d = ds.dataset(f"overturemaps-us-west-2/release/{RELEASE}/theme=base/type=land_use/", filesystem=fs, format="parquet")
f = ((pc.field("bbox", "xmax") > -97.20) & (pc.field("bbox", "xmin") < -97.00) & (pc.field("bbox", "ymax") > 32.80)
     & (pc.field("bbox", "ymin") < 32.95) & (pc.field("subtype") == "golf"))
pq.write_table(d.to_table(filter=f, columns=["id", "subtype", "class", "names", "geometry", "bbox"]), "golf_wide.parquet")

# USGS 3DEP 1 m DEM, 2018 Pecos-Dallas lidar, UTM 14N (EPSG:26914): the course's corner of one tile.
url = ("/vsicurl/https://prd-tnm.s3.amazonaws.com/StagedProducts/Elevation/1m/Projects/TX_Pecos_Dallas_2018_D19/"
       "TIFF/USGS_1M_14_x67y364_TX_Pecos_Dallas_2018_D19.tif")
ca = os.environ.get("AWS_CA_BUNDLE")
with rasterio.Env(**({"CURL_CA_BUNDLE": ca, "GDAL_CURL_CA_BUNDLE": ca} if ca else {}), GDAL_DISABLE_READDIR_ON_OPEN="EMPTY_DIR"):
    with rasterio.open(url) as src:
        w = from_bounds(675300, 3630700, 677700, 3634000, src.transform)
        np.save("dem.npy", src.read(1, window=w))
        open("dem_tr.txt", "w").write(repr(tuple(src.window_transform(w))[:6]))
print("ok")
