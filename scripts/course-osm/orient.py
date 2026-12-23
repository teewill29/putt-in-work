import pyarrow.parquet as pq, math, json, sys
import numpy as np
from shapely import wkb
from shapely.geometry import box
import shapely
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
rows=pq.read_table('golf_wide.parquet').to_pylist()
area=box(-97.135,32.795,-97.090,32.835)
lat0=32.815; lon0=-97.11; mx=111320*math.cos(math.radians(lat0)); my=110540
def xy(g): return shapely.transform(g, lambda c: np.c_[(c[:,0]-lon0)*mx,(c[:,1]-lat0)*my])
F={}
for r in rows:
    g=wkb.loads(r['geometry'])
    if g.intersects(area): F.setdefault(r['class'],[]).append(xy(g))
greens=sorted(F['green'],key=lambda g:-g.centroid.y)
fair=F['fairway']; bunk=F['bunker']
def rings(g): return [np.array(p.exterior.coords) for p in getattr(g,'geoms',[g])]
fig,axes=plt.subplots(4,5,figsize=(20,17),facecolor='#111')
for k,(g,ax) in enumerate(zip(greens,axes.flat)):
    c=np.array(g.centroid.coords[0])
    fw=min(fair,key=lambda f:f.distance(g))
    pts=np.vstack(rings(fw))
    far=pts[np.argmax(np.linalg.norm(pts-c,axis=1))]
    u=(c-far)/np.linalg.norm(c-far); rt=np.array([u[1],-u[0]])
    def tr(P): P=P-c; return P@rt, P@u
    ax.set_facecolor('#24401f')
    for f in fair:
        if f.distance(g)<60:
            for P in rings(f): ax.fill(*tr(P),color='#3d6b35',lw=0)
    for b in bunk:
        if b.distance(g)<35:
            for P in rings(b): ax.fill(*tr(P),color='#efe2bf',lw=0)
    for P in rings(g): ax.fill(*tr(P),color='#59c64a',lw=0)
    ax.set_xlim(-35,35); ax.set_ylim(-45,30); ax.set_aspect('equal'); ax.set_xticks([]); ax.set_yticks([])
    ax.set_title(f'#{k}  {g.area:.0f} m2  fairway {fw.distance(g):.0f} m',color='white',fontsize=14)
fig.savefig('greens_oriented.png',dpi=55,facecolor='#111',bbox_inches='tight')
print('ok')
