# python3 table_limits.py <OUT> [cases]: what each card waits for, per setting of CSR 256 (land/a_matrix.cmds): cycles (4 ns) per host write: for a done (131), the DMA port (132), the TLB lock (133), the DMA engine (82+84),
# loom_rx's write not taken (44); per packet sent: the packet limit (69), the shared port (70). Median of the runs. w = host writes (135), p = packets sent (91), thousand
import sys,glob,re,statistics as st
O=sys.argv[1]; C=sys.argv[2:] or ['one','both','ar','flow']; S=['0','1','2','4','8','12','15']
def rd(f):
    try: return {int(a[0]):int(a[-1]) for a in (l.split() for l in open(f)) if len(a)>1 and a[0].isdigit() and a[-1].isdigit()}
    except OSError: return {}
H=('w','p','done','port','TLB','DMA','rx stall','| limit','sq_wr','cnt wr/p')
for c in C:
    print(f'{c:5s}{"":12s}'+''.join(f'{h:>10s}' for h in H))
    for s in S:
        for d,n in (('loom_fpga','a1'),('loom_fpgab','81')):
            v=[]
            for k in range(1,9):
                a,b=rd(f'{O}/csr_{c}_l{s}_{k}.0.{d}'),rd(f'{O}/csr_{c}_l{s}_{k}.1.{d}')
                if not a or not b: continue
                x={i:b[i]-a.get(i,0) for i in b}; w=max(1,x.get(135,0)); p=max(1,x.get(91,0))
                v.append((w/1e3,p/1e3,x.get(131,0)/w,x.get(132,0)/w,x.get(133,0)/w,(x.get(82,0)+x.get(84,0))/w,x.get(44,0)/w,x.get(69,0)/p,x.get(70,0)/p,x.get(127,0)/p))
            if v: print(f'  LAND {s:>2s} {n} n{len(v)} '+''.join(f'{st.median(q):10.2f}' for q in zip(*v)))
