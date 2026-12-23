# python3 table_land.py <OUT> [chk]: the switches of CSR 256 side by side (land/a_matrix.cmds). Median of the runs; RCCL and flow: the slower GPU; MoE: dispatch + combine | whole round (with the experts), both GPUs.
# From the cards' counters around each run (busier card): counter writes (127); cycles waited for a done (131) per host write (135); cycles outgoing packets waited on the shared port (70) per packet sent (91)
import sys,re,glob,os,statistics as st
O=sys.argv[1]; S=['0','1','2','4','8','12','15']; N={'0':'0 as before','1':'1 ROOM','2':'2 OPEN','4':'4 NOCNT','8':'8 NOCNT_TX','12':'12 no counters','15':'15 all'}
def rd(f):
    try: return {int(a[0]):int(a[-1]) for a in (l.split() for l in open(f)) if len(a)>1 and a[0].isdigit() and a[-1].isdigit()}
    except OSError: return {}
def csr(n):
    r=[]
    for d in ('loom_fpga','loom_fpgab'):
        a,b=rd(f'{O}/csr_{n}.0.{d}'),rd(f'{O}/csr_{n}.1.{d}'); x={k:b[k]-a[k] for k in b if k in a}
        if x.get(48): r.append(x)
    return r
def med(v): return st.median(v) if v else None
def f(x,p=1): return '-' if x is None else f'{x:.{p}f}'
if len(sys.argv)>2:
    for s in ('0','4','8','12'):
        for i,x in enumerate(csr(f'chk_l{s}')): print(f'   LAND_CTL {s:>2} card {"a1 81".split()[i]}: {x.get(127,0)} counter writes for {x.get(91,0)} packets sent, {x.get(112,0)+x.get(251,0)} landed')
    sys.exit()
def runs(p): return sorted(glob.glob(f'{O}/{p}'))
def rccl(c,s):
    v=[]
    for k in range(1,9):
        u=[]
        for r in (0,1):
            for m in re.finditer(r'^ok .*67108864 B: wrong values 0 .*p50 ([\d.]+) us',open(p).read() if os.path.exists(p:=f'{O}/rccl_{c}_l{s}_{k}.rank{r}.log') else '',re.M): u.append(float(m[1]))
        if u: v.append(67108864/max(u)/1e3)
    return med(v),len(v)
def flow(s):
    v=[]
    for k in range(1,9):
        u=[med([float(x) for x in re.findall(r'both at once.*= ([\d.]+) GB/s',open(p).read())]) for p in runs(f'flow_l{s}_{k}.r?.log')]
        u=[x for x in u if x]
        if u: v.append(min(u))
    return med(v)
def moe(c,s,T):
    v=[]
    for p in runs(f'moe_{c}_l{s}_[0-9].gpu?.log'):
        m=re.search(rf'^ok .*MoE \S+ +{T} tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+).*wrong words 0',open(p).read(),re.M)
        if m: v.append([float(x) for x in m.groups()])
    return (med([a+b for a,b,_ in v]),med([a+b+e for a,b,e in v])) if v else (None,None)
print(f'{"LAND_CTL":16s}{"RCCL one way":>13s}{"both ways":>11s}{"all-reduce":>11s}{"copy both":>11s}   GB/s, 64 MiB (copy: 512 MiB streams)      runs')
for s in S:
    a,n=rccl('one',s)
    print(f'{N[s]:16s}{f(a,2):>13s}{f(rccl("both",s)[0],2):>11s}{f(rccl("ar",s)[0],2):>11s}{f(flow(s),2):>11s}{"":45s}{n}')
for c,t in (('pack','MoE packed'),('token','MoE token by token'),('store','MoE by GPU stores')):
    print(f'{t}, us (dispatch + combine | whole round)'); 
    for s in S: print(f'{N[s]:16s}'+''.join('{:>18s}'.format(f(moe(c,s,T)[0])+' | '+f(moe(c,s,T)[1])) for T in (32,128,512)))
print('counters, busier card: counter writes (thousand), cycles waited for a done per host write, cycles waited for the port per packet sent')
for c in ('one','both','flow'):
    for s in S:
        w=[]
        for k in range(1,9):
            x=csr(f'{c}_l{s}_{k}')
            if x: w.append((max(y.get(127,0) for y in x)/1e3,max(y.get(131,0)/max(1,y.get(135,0)) for y in x),max([y.get(70,0)/y[91] for y in x if y.get(91,0)>10000] or [0])))
        if w: print(f'{c:6s}{N[s]:16s}'+''.join(f'{med([q[i] for q in w]):10.1f}' for i in range(3)))
