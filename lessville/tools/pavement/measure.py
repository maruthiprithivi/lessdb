import numpy as np, math, json
from PIL import Image
from navgeom import *
m=np.asarray(Image.open(__import__('os').environ.get('PAVE_MASK','pave_mask.png')))>127
H,W=m.shape
EXCL=[(90,0,430,330),(600,0,1090,335),(1200,0,1536,365)]
for x0,y0,x1,y1 in EXCL: m[y0:y1,x0:x1]=False
np.save('mask_excl.npy',m)
def inm(x,y):
    xi,yi=int(round(x)),int(round(y))
    return 0<=xi<W and 0<=yi<H and m[yi,xi]
def ext(p,n,cap=90,gap=3):
    # distance along n until pavement ends (allow gaps<=gap)
    last=0; miss=0
    for t in range(0,cap+1):
        if inm(p[0]+n[0]*t,p[1]+n[1]*t): last=t; miss=0
        else:
            miss+=1
            if miss>gap: break
    return last
rows=[]
for a,b,h in C:
    A,B=N[a],N[b]; L=math.dist(A,B); d=((B[0]-A[0])/L,(B[1]-A[1])/L); n=(-d[1],d[0])
    ws=[];ls=[];rs=[]
    for s in np.arange(25,L-25,5):
        p=(A[0]+d[0]*s,A[1]+d[1]*s)
        if not (0<=p[0]<W and 0<=p[1]<H): continue
        if not inm(*p): ws.append(0); ls.append(0); rs.append(0); continue
        l=ext(p,n); r=ext(p,(-n[0],-n[1])); ls.append(l); rs.append(r); ws.append(l+r)
    ws=np.array(ws) if ws else np.array([0])
    rows.append(dict(edge=f"{a}-{b}",old=2*h,L=round(L),n=len(ws),min=int(ws.min()),p10=int(np.percentile(ws,10)),med=int(np.median(ws)),
        offline=int((ws==0).sum()),lmed=int(np.median(ls or [0])),rmed=int(np.median(rs or [0]))))
for r in rows: print(r)
json.dump(rows,open('widths_raw.json','w'),indent=1)
