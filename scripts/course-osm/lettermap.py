exec(open('tools/lidar.py').read())
import string
holes=[k for k in range(len(greens)) if k not in (2,3)]
known={7:'1',16:'2'}
letters={}; L=iter(string.ascii_uppercase)
for k in holes:
    if k not in known: letters[k]=next(L)
fig,ax=plt.subplots(figsize=(13,15),facecolor='#111'); ax.set_facecolor('#1b2b17')
cols={'fairway':'#3d6b35','tee':'#9a9a9a','bunker':'#efe2bf','water_hazard':'#3b6fd1','green':'#59c64a'}
for cl in ['fairway','water_hazard','tee','bunker','green']:
    for g in F.get(cl,[]):
        for p in getattr(g,'geoms',[g]): ax.fill(*p.exterior.xy,color=cols[cl],lw=0)
for k,g in enumerate(greens):
    lab=known.get(k) or letters.get(k) or 'practice'
    col='#ffd23f' if k in known else 'white'
    ax.annotate(lab,(g.centroid.x,g.centroid.y),xytext=(14,10),textcoords='offset points',color=col,fontsize=17 if k in known or k in letters else 10,fontweight='bold',
                bbox=dict(boxstyle='round,pad=0.25',fc='#000',ec=col,alpha=0.85))
ax.set_aspect('equal'); ax.axis('off')
ax.set_title('Texas Star greens from OpenStreetMap · yellow = confirmed hole numbers · which hole is each letter?',color='white',fontsize=14)
fig.savefig('texas_star_letters.png',dpi=80,facecolor='#111',bbox_inches='tight')
json.dump({str(k):v for k,v in letters.items()},open('letters.json','w'))
print(letters)
