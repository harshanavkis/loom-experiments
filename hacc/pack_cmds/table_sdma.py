# python3 table_sdma.py <Loom OUT> <RDMA OUT>: Loom's copy engine started by the GPU (gpu_sdma pair, land/f_sdma.cmds, LAND_CTL 0 and 12) next to GPU-initiated RDMA at its best (gpu_rdma lat / stream): one way us (round trip / 2),
# 64 MiB in messages GB/s; median (lowest-highest) of the runs, both directions for Loom
import re,sys,glob,statistics as st,collections
O,R=sys.argv[1:3]; r=collections.defaultdict(list); bad=0; fail=[]; n=0
for s in ('0','12'):
    for f in sorted(glob.glob(f'{O}/sdma_l{s}_from_gpu?_[0-9].log')):
        t=open(f,errors='replace').read(); n+=1
        if not re.search(r'GPU SDMA \S*\s*PASS|GPU SDMA PASS',t): fail.append(f.split('/')[-1])
        for b,w,x,q in re.findall(r'net, gpu +(\d+) B, window (\d+): round trip us p0 [\d.]+ p50 ([\d.]+).*?wrong words (\d+)',t): bad+=int(q); w=='16' and r['us',int(b),s].append(float(x)/2)
        for b,x,q in re.findall(r'stream 64 MiB in +(\d+) B copies, window 16: [\d.]+ ms = ([\d.]+) GB/s.*?wrong words (\d+)',t): bad+=int(q); r['GB/s',int(b),s].append(float(x))
for f in glob.glob(f'{R}/rdma_*_best_*.gpu?.log'):
    t=open(f,errors='replace').read()
    for b,x in re.findall(r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',t): r['us',int(b),'rdma'].append(float(x))
    for b,x in re.findall(r'stream, messages of +(\d+) B, 64 MiB until the echo: p50 +[\d.]+ us = +([\d.]+)',t): r['GB/s',int(b),'rdma'].append(float(x))
print(f'Loom: {n} runs, wrong words {bad}, failed {fail or "none"}'); print(f'{"":>16s}{"Loom, 0":>24s}{"Loom, 12":>24s}{"RDMA best":>24s}')
for k in ('us','GB/s'):
    for b in sorted({x[1] for x in r if x[0]==k}): print(f'{b:>10d} B {k:4s}'+''.join('{:>24s}'.format(f'{st.median(v):.2f} ({min(v):.2f}-{max(v):.2f})' if (v:=r.get((k,b,s))) else '-') for s in ('0','12','rdma')))
