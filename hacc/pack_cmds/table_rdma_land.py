# python3 table_rdma_land.py <OUT>: GPU-initiated RDMA with the switches of CSR 256 (rdma_land/a_rdma_land.cmds), median of the runs; MoE: whole round (dispatch + experts + combine), both GPUs
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; S=['0','4','8','12','14']; r=collections.defaultdict(list); bad=0; fail=[]
for f in sorted(glob.glob(f'{O}/rdma_*_l*_[0-9].gpu?.log')):
    m=re.match(r'rdma_(lat|stream|direct|pack|bi)_l(\d+)_\d\.gpu',os.path.basename(f)); t=open(f,errors='replace').read()
    if not m: continue
    if not re.search(r'GPU RDMA \w+ PASS',t): fail.append(os.path.basename(f))
    for a in re.findall(r'wrong (?:words|marks)(?: in the target)? (\d+)|(\d+) wrong words',t): bad+=int(a[0] or a[1])
    s=m[2]
    for b,x in re.findall(r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',t): r['1 one way us',int(b),s].append(float(x))
    for b,x in re.findall(r'stream, messages of +(\d+) B, 64 MiB until the echo: p50 +[\d.]+ us = +([\d.]+)',t): r['2 stream GB/s',int(b),s].append(float(x))
    for n,x in re.findall(r'ok   bi (.+?) +rep \d: .*?= ([\d.]+) GB/s',t): r['3 copies GB/s',2 if 'both' in n else 1,s].append(float(x))
    for T,d,c,e in re.findall(r'MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',t): r[f'4 MoE {m[1]} us',int(T),s].append(float(d)+float(c)+float(e))
print('wrong words',bad,'| failed',fail or 'none'); print(f'{"":26s}'+''.join(f'{"LAND "+s:>10s}' for s in S))
for k,b in sorted({x[:2] for x in r}): print(f'{k[2:]:16s}{b:>9d} '+''.join(f'{st.median(r[k,b,s]):10.2f}' if r.get((k,b,s)) else f'{"-":>10s}' for s in S))
