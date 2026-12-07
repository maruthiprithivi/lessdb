import numpy as np, math, json
from navgeom import *
m=np.load('mask_excl.npy'); H,W=m.shape
def run_best(p,n,span=70,gap=2):
    vals=[]
    for t in range(-span,span+1):
        x,y=int(round(p[0]+n[0]*t)),int(round(p[1]+n[1]*t))
        vals.append(0<=x<W and 0<=y<H and m[y,x])
    # fill gaps<=gap
    v=np.array(vals,dtype=int)
    best=(0,0,0); i=0
    while i<len(v):
        if v[i]:
            j=i; miss=0; last=i
            while j<len(v):
                if v[j]: last=j; miss=0
                else:
                    miss+=1
                    if miss>gap: break
                j+=1
            if last-i+1>best[0]: best=(last-i+1,i-span,last-span)
            i=last+1
        else: i+=1
    return best
out=[]
for a,b,h in C:
    A,B=N[a],N[b]; L=math.dist(A,B); d=((B[0]-A[0])/L,(B[1]-A[1])/L); n=(-d[1],d[0])
    ws=[]; cs=[]
    for s in np.arange(30,L-30,4):
        p=(A[0]+d[0]*s,A[1]+d[1]*s)
        if not (0<=p[0]<W and 0<=p[1]<H): continue
        w,lo,hi=run_best(p,n); ws.append(w); cs.append((lo+hi)/2)
    if not ws: out.append(dict(edge=f"{a}-{b}",old=2*h,note="off map")); continue
    ws=np.array(ws)
    out.append(dict(edge=f"{a}-{b}",old=2*h,L=round(L),min=int(ws.min()),p10=int(np.percentile(ws,10)),med=int(np.median(ws)),
      f80=round(float((ws>=80).mean()),2),f54=round(float((ws>=54).mean()),2),centre_shift_med=round(float(np.median(cs)),1)))
for r in out: print(r)
json.dump(out,open('widths.json','w'),indent=1)
