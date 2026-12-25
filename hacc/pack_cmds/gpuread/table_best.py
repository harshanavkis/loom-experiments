# python3 table_best.py <gpuread folder>: RDMA with read requests of 512 B (as always) and 128 B: medians of 3 passes (h_best.cmds)
import sys,re,glob,statistics as st,collections
O=sys.argv[1]; m=collections.defaultdict(list); rd=lambda f: open(f,errors='replace').read()
for q in (512,128):
    for f in glob.glob(f'{O}/rdma_hb{q}_*.log'):
        t=rd(f)
        for b,x in re.findall(r'^ok .*?ping-pong +(\d+) B: one way p50 +([\d.]+)',t,re.M): m['one way us, '+b+' B',q].append(float(x))
        for b,x in re.findall(r'^ok .*?messages of +(\d+) B, 64 MiB.*?= +([\d.]+) GB/s',t,re.M): m['stream GB/s, '+b+' B',q].append(float(x))
        for x in re.findall(r'^ok   bi both at once.*?= ([\d.]+) GB/s',t,re.M): m['both ways GB/s',q].append(float(x))
        for T,a,b,e in re.findall(r'^ok .*?MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',t,re.M): m[f'MoE us, {T} tokens'+(' (area)' if '_xl_' in f else ''),q].append(float(a)+float(b)+float(e))
print(f'{"":28s}{"512 B":>10s}{"128 B":>10s}')
for k in sorted({k[0] for k in m},key=lambda k:(k.split(',')[0],'area' in k,int((re.findall(r'\d+',k) or [0])[-1]))):
    a,b=(st.median(m[k,q]) if m.get((k,q)) else float('nan') for q in (512,128)); print(f'{k:28s}{a:10.2f}{b:10.2f}{(b/a-1)*100:+7.1f} %   n {len(m.get((k,512),[]))}/{len(m.get((k,128),[]))}')
