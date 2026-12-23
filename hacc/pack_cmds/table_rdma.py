# python3 table_rdma.py <Loom OUT> <RDMA OUT>: Loom (GPU's own stores gpu_pp, copy engine gpu_sdma pair, gpu_moe) against GPU-initiated RDMA (gpu_rdma lat / stream / moe, perf_rdma image); medians over the runs
import re,sys,glob,statistics as st,collections
L,R=sys.argv[1:3]; D=lambda: collections.defaultdict(list); bad=0
def rd(pat,rx,o,key,val):
    global bad
    for f in sorted(glob.glob(pat)):
        for l in open(f,errors='replace'):
            if l.startswith('FAIL'): bad+=1
            m=re.search(rx,l)
            if m and l.startswith('ok'):
                o[key(m)].append(val(m)); w=re.search(r'wrong [a-z ]+?(\d+)',l); bad+=bool(w and w[1]!='0')
pp0,pp1,sd,sds,rl,rs,lm,rm=[D() for _ in range(8)]
g=r'GPU <-> GPU +(\d+) B one-way us: p0 [\d.]+ p50 ([\d.]+)'
rd(f'{L}/pp_p0-*.client.log',g,pp0,lambda m:int(m[1]),lambda m:float(m[2])); rd(f'{L}/pp_p1-*.client.log',g,pp1,lambda m:int(m[1]),lambda m:float(m[2]))
rd(f'{L}/sdma_from_gpu?_?.log',r'(?:pair|net), gpu +(\d+) B, window (?:16|32): round trip us p0 [\d.]+ p50 ([\d.]+)',sd,lambda m:int(m[1]),lambda m:float(m[2])/2)
rd(f'{L}/sdma_from_gpu?_?.log',r'(?:pair|net), gpu +stream 64 MiB in +(\d+) B copies, window (\d+): [\d.]+ ms = ([\d.]+) GB/s',sds,lambda m:(int(m[1]),int(m[2])),lambda m:float(m[3]))
rd(f'{R}/rdma_lat_*.gpu0.log',r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',rl,lambda m:int(m[1]),lambda m:float(m[2]))
rd(f'{R}/rdma_stream_*.gpu0.log',r'messages of +(\d+) B, 64 MiB until the echo: p50 +([\d.]+) us = +([\d.]+) GB/s',rs,lambda m:int(m[1]),lambda m:float(m[3]))
x=r'MoE (copy|pack|direct) +(\d+) tokens.*dispatch p50 +([\d.]+) us, combine +([\d.]+) us, together +([\d.]+) us'
rd(f'{L}/moe_on?.gpu0.log',x,lm,lambda m:(m[1],int(m[2])),lambda m:float(m[5])); rd(f'{R}/rdma_moe_*.gpu0.log',x,rm,lambda m:(m[1],int(m[2])),lambda m:float(m[5]))
q=lambda d,k:(f'{st.median(d[k]):.2f}' if d.get(k) else '-')
print('failures or wrong values:',bad); print('\nONE WAY, GPU memory -> the other GPU, us p50\n%9s %14s %14s %14s %14s'%('bytes','stores PACK off','stores PACK on','copy engine','RDMA by GPU'))
for k in sorted(set(pp1)|set(sd)|set(rl)): print('%9d %14s %14s %14s %14s'%(k,q(pp0,k),q(pp1,k),q(sd,k),q(rl,k)))
print('\nSTREAM 64 MiB, GB/s by message size (n runs)\n%9s %12s %12s %12s'%('bytes','copy eng w16','copy eng w32','RDMA by GPU'))
for k in sorted({a for a,_ in sds}|set(rs)): print('%9d %12s %12s %12s  (%d, %d)'%(k,q(sds,(k,16)),q(sds,(k,32)),q(rs,k),len(sds.get((k,32),[])),len(rs.get(k,[]))))
print('\nMoE dispatch + combine together, us p50\n%7s %11s %11s %13s %11s'%('tokens','Loom direct','Loom pack','RDMA direct','RDMA pack'))
for t in sorted({k[1] for k in lm}|{k[1] for k in rm}): print('%7d %11s %11s %13s %11s'%(t,q(lm,('copy',t)),q(lm,('pack',t)),q(rm,('direct',t)),q(rm,('pack',t))))
