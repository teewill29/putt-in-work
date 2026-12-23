exec(open('tools/lidar.py').read())
k=int(sys.argv[1]); rot=float(sys.argv[2]); out=sys.argv[3]
g=greens[k]; cx,cy=g.centroid.x,g.centroid.y
X,Y,Z=zgrid(cx-40,cx+40,cy-40,cy+40)
Zs=ndimage.gaussian_filter(Z,1.5)
gy,gx=np.gradient(Zs,-1.0,1.0)  # rows go south
inside=Path(np.array(g.exterior.coords)).contains_points(np.c_[X.ravel(),Y.ravel()]).reshape(X.shape)
th=math.radians(rot); R=np.array([[math.cos(th),-math.sin(th)],[math.sin(th),math.cos(th)]])
def tr(x,y): P=np.stack([x-cx,y-cy],-1)@R.T; return P[...,0],P[...,1]
SX,SY=tr(X,Y)
fig,ax=plt.subplots(1,2,figsize=(12,6),facecolor='#111')
for i,(val,cm,lab) in enumerate([(Zs,'jet','elevation (red high)'),(np.hypot(gx,gy)*100,'turbo','slope %')]):
    A=ax[i]; A.set_facecolor('#24401f')
    v=np.ma.masked_where(~inside,val)
    m=A.pcolormesh(SX,SY,v,cmap=cm,shading='auto', vmin=(None if i==0 else 0), vmax=(None if i==0 else 5))
    s=3; mm=inside[::s,::s]; U,V=-gx[::s,::s],-gy[::s,::s]
    VU=np.stack([U,V],-1)@R.T
    A.quiver(SX[::s,::s][mm],SY[::s,::s][mm],VU[...,0][mm],VU[...,1][mm],color='white',scale=0.5)
    ex=np.array(g.exterior.coords); A.plot(*tr(ex[:,0],ex[:,1]),color='#9f9',lw=1.5)
    for bk in F['bunker']:
        if bk.distance(g)<30: bx=np.array(bk.exterior.coords); A.fill(*tr(bx[:,0],bx[:,1]),color='#efe2bf')
    A.set_aspect('equal'); A.set_xlim(-22,22); A.set_ylim(-26,22); A.set_title(lab,color='white'); A.axis('off')
    cb=fig.colorbar(m,ax=A,fraction=0.04); cb.ax.tick_params(colors='white')
zin=Zs[inside]; print(f'green {k}: relief {zin.max()-zin.min():.2f} m, mean slope {np.mean(np.hypot(gx,gy)[inside])*100:.1f}%')
fig.savefig(out,dpi=70,facecolor='#111',bbox_inches='tight')
