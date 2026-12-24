# python3 table_loom_rdma.py <rdma_land OUT>: RDMA at its best (best setting of CSR 256 or number of posting work-groups for each row, medians of table_rdma_land.py's runs) against Loom with LAND_CTL 12 (medians of 2026-12-24, README 3.17)
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list)
for f in glob.glob(f'{O}/rdma_*_[0-9].gpu?.log'):
    b=os.path.basename(f); m=re.match(r'rdma_(lat|stream|direct|pack|bi)_l(\d+)_\d\.gpu',b) or re.match(r'rdma_(?=par\d_(stream|direct))(par\d)_\w+_\d\.gpu',b)      # parN: N work-groups post the commands (GPU_RDMA_PAR), LAND_CTL 12
    if not m:      # the repeat (b_rdma_par.cmds): latw0 / latw1 = flags looked at as before / as Loom does; packf0 = as before; f1 = one cache discard (MOE_ONEFENCE=1); directpNf1: N posting work-groups too
        m=re.match(r'rdma_(lat)(w[01])_\d\.gpu',b) or re.match(r'rdma_(pack|direct)(p?\d?f[01](?:w1)?)_\d\.gpu',b)
        if not m: continue
    t=open(f,errors='replace').read(); s=m[2]
    for b,x in re.findall(r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',t): r['one way',int(b),s].append(float(x))
    for b,x in re.findall(r'stream, messages of +(\d+) B, 64 MiB until the echo: p50 +[\d.]+ us = +([\d.]+)',t): r['stream',int(b),s].append(float(x))
    for n,x in re.findall(r'ok   bi (.+?) +rep \d: .*?= ([\d.]+) GB/s',t): r['both ways',0,s].append(float(x)) if 'both' in n else None
    for T,d,c,e in re.findall(r'MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',t): r['MoE '+m[1],int(T),s].append(float(d)+float(c)+float(e))
L=[('one way',64,7.4),('one way',4096,7.4),('one way',16384,8.0),('one way',65536,10.1),('stream',4096,9.9),('stream',16384,11.6),('stream',65536,12.0),('both ways',0,11.95)]
f1=any('f1' in s for _,_,s in r); L+=[('MoE',32,51.5),('MoE',128,131.1),('MoE',512,402.7)] if f1 else [('MoE',32,71.0),('MoE',128,151.5),('MoE',512,418.8)]      # f1: both sides with one cache discard (README 3.19), else both without
print(f'{"":22s}{"Loom":>8s}{"RDMA off":>10s}{"RDMA best":>11s} (setting)   Loom ahead by')
for k,b,l in L:
    c={}
    for (n,x,s),v in r.items():
        if n.startswith(k) and x==b and (k!='MoE' or not f1 or 'f1' in s): c[n,s]=st.median(v)
    if not c: continue
    up=k in('stream','both ways'); f=max if up else min; w=f(c,key=c.get); off=f([v for (n,s),v in c.items() if s in('0','par1','w0','f0')] or [float('nan')]); q=c[w]
    print(f'{k:10s}{b:>7d} {"GB/s" if up else "us":4s}{l:8.2f}{off:10.2f}{q:11.2f} ({w[0].split()[-1]+" " if k=="MoE" else ""}{w[1]})'.ljust(62)+f'{(l/q-1)*100 if up else (1-l/q)*100:5.0f} % {"faster" if up else "less time"}')
