# python3 table_stamps.py <OUT> <name> [block]: stamp_rec dumps of both cards (stamps_<name>.<card>.gz): each transfer (split at pauses > 6 us) in blocks of packets: GB/s at each point and the median latencies, us
import sys,gzip,statistics as st,collections
O,N=sys.argv[1:3]; B=int(sys.argv[3]) if len(sys.argv)>3 else 64; C=250.0   # cycles a us
def rd(c):
    P=collections.defaultdict(dict)
    for l in gzip.open(f'{O}/stamps_{N}.{c}.gz','rt'):
        if l[0] in '#p': continue
        a=l.split()
        if len(a)==3: P[int(a[0])][int(a[1])]=int(a[2])
    return P
def seq(P,p): return sorted(P[p].items())
def segs(e,gap=1500):
    s=[[e[0]]]
    for a,b in zip(e,e[1:]):
        if b[1]-a[1]>gap: s.append([])
        s[-1].append(b)
    return s
for c in ('loom_fpga','loom_fpgab'):
    P=rd(c); print(f'== {N} {c}: events kept',{p:len(P[p]) for p in sorted(P,key=str)})
    for name,p0,others in ((('SENDS (1 packet formed, 2 to the network stack, 3 acked)',1,(2,3)) if P[1] else ('SENDS (0 data in from the read, 2 to the network stack, 3 acked)',2,(3,))),('RECEIVES (5 from the stack, 6 landing posted, 7 first beat out, 8 landing done)',5,(6,7,8))):
        if not P[p0]: continue
        S=[s for s in segs(seq(P,p0)) if len(s)>=3*B]
        for s in S[-3:]:
            i0=s[0][0]; t0=s[0][1]; print(f'  {name}: {len(s)} packets, {(s[-1][1]-t0)/C:.0f} us')
            # other points: same order, matched by count from their own end of ring: events of the ring are numbered from the arm; align by nearest time at the first packet
            al={}
            for q in others:
                e=seq(P,q); k=next((i for i,x in enumerate(e) if x[1]>=t0),None); al[q]=e[k:k+len(s)] if k is not None else []
            for b in range(0,len(s)-B//2,B):
                blk=s[b:b+B]; o=f'    {b:4d}: {4096*(len(blk)-1)/((blk[-1][1]-blk[0][1])/250e6)/1e9:5.1f}'
                for q in others:
                    a=al[q][b:b+B]; o+=f' | {q}: {4096*(len(a)-1)/((a[-1][1]-a[0][1])/250e6)/1e9:5.1f}' if len(a)>2 and a[-1][1]>a[0][1] else f' | {q}:   -  '
                    if len(a)==len(blk): o+=f' {st.median((y[1]-x[1])/C for x,y in zip(blk,a)):5.1f}us'
                print(o)
