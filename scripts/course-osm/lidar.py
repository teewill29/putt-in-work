import math, numpy as np, pyarrow.parquet as pq, shapely, sys, json
from shapely import wkb, affinity
from shapely.geometry import box, Point
from pyproj import Transformer
from scipy import ndimage
from matplotlib.path import Path
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
T=Transformer.from_crs('EPSG:4326','EPSG:26914',always_xy=True)
rows=pq.read_table('golf_wide.parquet').to_pylist()
area=box(-97.135,32.795,-97.090,32.835)
def utm(g): return shapely.transform(g, lambda c: np.c_[T.transform(c[:,0],c[:,1])])
F={}
for r in rows:
    g=wkb.loads(r['geometry'])
    if g.intersects(area): F.setdefault(r['class'],[]).append(utm(g))
greens=sorted(F['green'],key=lambda g:-g.centroid.y)
dem=np.load('dem.npy').astype(float); a,b,c0,d,e,f0=eval(open('dem_tr.txt').read())  # x = c0 + col, y = f0 - row
def zgrid(x0,x1,y0,y1):
    c=slice(int(x0-c0),int(x1-c0)); r=slice(int(f0-y1),int(f0-y0)); Z=dem[r,c]
    X=c0+np.arange(c.start,c.stop)+0.5; Y=f0-(np.arange(r.start,r.stop)+0.5); return list(np.meshgrid(X,Y))+[Z]
