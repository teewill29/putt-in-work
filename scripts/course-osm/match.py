import json, sys, math
import numpy as np
from shapely.geometry import Polygon
from shapely import affinity
import pyarrow.parquet as pq, shapely
from shapely import wkb
from shapely.geometry import box
rows=pq.read_table('golf_wide.parquet').to_pylist()
area=box(-97.135,32.795,-97.090,32.835)
lat0=32.815; lon0=-97.11; mx=111320*math.cos(math.radians(lat0)); my=110540
def xy(g): return shapely.transform(g, lambda c: np.c_[(c[:,0]-lon0)*mx,(c[:,1]-lat0)*my])
greens=sorted([xy(wkb.loads(r['geometry'])) for r in rows if r['class']=='green' and wkb.loads(r['geometry']).intersects(area)],key=lambda g:-g.centroid.y)
def norm(p):
    p=affinity.translate(p,-p.centroid.x,-p.centroid.y); return affinity.scale(p,1/math.sqrt(p.area),1/math.sqrt(p.area),origin=(0,0))
for f in sys.argv[1:]:
    d=json.load(open(f)); P=np.array(d['green']); P[:,1]*=-1  # screen y down -> up
    s=norm(Polygon(P).buffer(0))
    res=[]
    for k,g in enumerate(greens):
        if k in (2,3): continue
        n=norm(g if g.geom_type=='Polygon' else max(g.geoms,key=lambda q:q.area))
        best=max((s.intersection(affinity.rotate(n,a,origin=(0,0))).area/s.union(affinity.rotate(n,a,origin=(0,0))).area,a) for a in range(0,360,3))
        res.append((round(best[0],3),k,best[1], round(g.area)))
    res.sort(reverse=True); print(f, res[:4])
    # scale: screen px per meter for the best match
    k=res[0][1]; print('  px/m', math.sqrt(Polygon(P).area/greens[k].area))
