# python3 table_why.py <OUT>: every moe_<variant>_<k> of a run: dispatch, combine, together (us, mean of both GPUs' p50, median over runs), rate of rows 1/4..3/4 in the dispatch
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; bad=0; fail=[]
runs=collections.defaultdict(dict)
for f in sorted(glob.glob(f'{O}/moe_*_[0-9].gpu?.log')+glob.glob(f'{O}/rdma_*_[0-9].gpu?.log')):
    m=re.match(r'(?:moe|rdma)_(.+)_(\d)\.gpu(\d)\.log',os.path.basename(f)); t=open(f,errors='replace').read()
    if 'MoE' not in t: continue
    if not re.search(r'(GPU MOE|GPU RDMA moe) PASS',t): fail.append(os.path.basename(f))
    for x in re.finditer(r'MoE (\w+) +(\d+) tokens a GPU \( *(\d+) out, +(\d+) in.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us, together +([\d.]+) us.*?wrong words (\d+).*?\n.*?first word here ([-\d.]+), last word ([-\d.]+), flag ([-\d.]+)\n.*?np/4 ([-\d.]+), np/2 ([-\d.]+), 3np/4 ([-\d.]+)',t):
        n=int(x[4]); bad+=int(x[8]); q1,q3=float(x[12]),float(x[14]); rate=((n*3//4)-(n//4))*8.192/(q3-q1) if q3>q1>0 else float('nan')
        runs[m[1],int(x[2])].setdefault(m[2],[]).append((float(x[5]),float(x[6]),float(x[7]),rate))
Ts=sorted({k[1] for k in runs}); print('wrong words',bad,'| failed',fail or 'none'); print('%-22s'%'variant','  '.join('%-34s'%f'{T} tokens: disp comb both GB/s' for T in Ts))
for v in dict.fromkeys(k[0] for k in runs):
    o='%-22s'%v
    for T in Ts:
        d=[[st.mean(c) for c in zip(*g)] for g in runs.get((v,T),{}).values() if len(g)==2]
        o+=' %-35s'%(' '.join('%6.1f'%st.median(c) for c in zip(*d))+f' n{len(d)}' if d else '-')
    print(o)
