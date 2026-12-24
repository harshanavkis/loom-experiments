# python3 table_pool.py <OUT>: RCCL over Loom, 64 MiB, GB/s (slower rank, median of the runs) with several buffers in one window (final/d_pool.cmds): windows used by send both ways / all-to-all
import sys,re,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list); w=collections.defaultdict(int)
for f in glob.glob(f'{O}/rccl_*_[0-9].rank0.log'):
    m=re.match(r'rccl_(fin|pd|p4|pb|nb|x)_(one|both|ar|a2a|a2o|a2s|a2m|a2x)_\d\.rank0',os.path.basename(f))
    if not m or not os.path.exists(f.replace('rank0','rank1')): continue
    t=[open(f.replace('rank0','rank'+g),errors='replace').read() for g in '01']; v=[float(x) for y in t for x in re.findall(r'^ok .* 67108864 B: wrong values 0 .*p50 ([\d.]+) us',y,re.M)]
    if v: r[m[1],m[2]].append(67108.864/max(v)); w[m[1]]=max(w[m[1]],len(re.findall(r'window \d+ = ',t[0])))
N={'fin':'best setting, a window a buffer','nb':'the same, new library, pool off','pb':'best setting, shared windows','p4':'4 channels for all, shared','pd':"RCCL's OWN DEFAULTS, shared"}
print(f'{"64 MiB, GB/s":34s}'+''.join(f'{h:>12s}' for h in ('one way','both ways','all-reduce','all-to-all','windows')))
for k,n in N.items():
    if any(x[0]==k for x in r): print(f'{n:34s}'+''.join(f'{st.median(r[k,o]):12.2f}' if r.get((k,o)) else f'{"-":>12s}' for o in ('one','both','ar','a2a'))+f'{w[k]:12d}')
