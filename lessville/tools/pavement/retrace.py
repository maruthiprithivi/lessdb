import numpy as np, math, json
from PIL import Image, ImageDraw
from navgeom import *
from measure2 import run_best, m
NEED_NN, NEED_NB = 80, 54
rows=[]; newq={}
for a,b,h in C:
    A,B=N[a],N[b]; L=math.dist(A,B); d=((B[0]-A[0])/L,(B[1]-A[1])/L); n=(-d[1],d[0])
    los=[];his=[];ws=[]
    for s in np.arange(30,L-30,4):
        p=(A[0]+d[0]*s,A[1]+d[1]*s)
        if not (0<=p[0]<1536 and 0<=p[1]<1024): continue
        w,lo,hi=run_best(p,n)
        ws.append(w)
        if lo<=0<=hi: los.append(lo); his.append(hi)
    if not ws: continue
    ws=np.array(ws)
    if los and len(los)>=0.6*len(ws):
        lo=float(np.percentile(los,75))+2; hi=float(np.percentile(his,25))-2
    else: lo,hi=-h,h
    lo=min(lo,-h); hi=max(hi,h)   # never narrower than today
    pw=hi-lo
    rows.append(dict(street=f"{a}-{b}",len=round(L),old=2*h,painted_med=int(np.median(ws)),painted_p10=int(np.percentile(ws,10)),
        frac80=round(float((ws>=80).mean()),2),frac54=round(float((ws>=54).mean()),2),new=round(pw),
        nn="yes" if pw>=NEED_NN else "no",nb="yes" if pw>=NEED_NB else "no"))
    newq[f"{a}-{b}"]=(lo,hi)
json.dump(dict(rows=rows,newq=newq),open('retrace.json','w'),indent=1)
print("| street | length | old polygon | painted median | painted p10 | share >=80 | share >=54 | proposed re-trace (continuous band) | named pair 80 | named+bg 54 |")
for r in rows: print(f"| {r['street']} | {r['len']} | {r['old']} | {r['painted_med']} | {r['painted_p10']} | {r['frac80']} | {r['frac54']} | {r['new']} | {r['nn']} | {r['nb']} |")
