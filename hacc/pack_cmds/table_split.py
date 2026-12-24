# python3 table_split.py <OUT>: MoE rounds in parts (area/d_split.cmds, rdma_land/b_rdma_par.cmds): dispatch, experts (barrier + fence | rows | barrier), combine, whole round; us, median over the runs and both GPUs
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list)
for f in glob.glob(f'{O}/moe_*_[0-9].gpu?.log')+glob.glob(f'{O}/rdma_*_[0-9].gpu?.log'):
    n=re.match(r'(?:moe|rdma)_(.+)_\d\.gpu',os.path.basename(f))[1]; t=open(f,errors='replace').read()
    p={int(T):list(map(float,x)) for T,*x in re.findall(r'experts in parts \w+ +(\d+): barrier and fence ([\d.]+), rows \(work-group 0\) ([\d.]+), barrier ([\d.]+)',t)}
    for T,d,c,e in re.findall(r'MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',t):
        d,c,e=float(d),float(c),float(e); r[int(T),n].append([d,e]+p.get(int(T),[0,0,0])+[c,d+e+c])
print(f'{"tokens":>6s} {"variant":14s}'+''.join(f'{h:>10s}' for h in ('dispatch','experts','=barrier','+rows','+barrier','combine','WHOLE')))
for T,n in sorted(r): print(f'{T:6d} {n:14s}'+''.join(f'{st.median(x):10.1f}' for x in zip(*r[T,n])))
