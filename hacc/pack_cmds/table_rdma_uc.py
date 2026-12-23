# python3 table_rdma_uc.py <OUT>: GPU-initiated RDMA (gpu_rdma) as it was / with one write-back a batch / with the command page uncached too; median (lowest-highest) over the runs; MoE: both GPUs
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list); bad=0; runs=collections.Counter(); fail=[]
for f in sorted(glob.glob(f'{O}/rdma_*.gpu?.log')):
    m=re.match(r'rdma_(lat|stream|direct|pack|bi)_(.+)_(\d)\.gpu(\d)\.log',os.path.basename(f)); t=open(f,errors='replace').read()
    if not m: continue
    mode,v,k,g=m.groups()
    if not re.search(r'GPU RDMA \w+ PASS',t): fail.append(os.path.basename(f))
    for a in re.findall(r'wrong (?:words|marks)(?: in the target)? (\d+)|(\d+) wrong words',t): bad+=int(a[0] or a[1])
    for s,x in re.findall(r'ping-pong +(\d+) B: one way p50 +([\d.]+) us',t): r['one way us',int(s),v].append(float(x))
    for s,x in re.findall(r'stream, messages of +(\d+) B, 64 MiB until the echo: p50 +[\d.]+ us = +([\d.]+)',t): r['64 MiB stream GB/s',int(s),v].append(float(x))
    for T,x in re.findall(r'MoE \w+ +(\d+) tokens.*?together +([\d.]+) us',t): r['MoE '+mode+' us',int(T),v].append(float(x))
    for n,x in re.findall(r'ok   bi (.+?) +rep \d: .*?= ([\d.]+) GB/s',t): r['both ways GB/s','both' if 'both' in n else 'alone',v].append(float(x))
print('wrong words',bad,'| failed logs',fail or 'none')
for kind in dict.fromkeys(k[0] for k in r):
    V=sorted({k[2] for k in r if k[0]==kind},key=['asis','batch','batch_c4','uc','uc_c1','uc_c4','uc_c8','awake_uc_c4','best','best_c4'].index); print('\n%-20s'%kind,''.join('%26s'%v for v in V))
    for s in sorted({k[1] for k in r if k[0]==kind},key=str if 'both' in kind else int):
        print('%20s '%s,''.join('%26s'%(f'{st.median(r[kind,s,v]):.2f} ({min(r[kind,s,v]):.2f}-{max(r[kind,s,v]):.2f})' if r[kind,s,v] else '-') for v in V))
