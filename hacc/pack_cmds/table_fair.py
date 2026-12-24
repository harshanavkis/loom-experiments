# python3 table_fair.py <Loom OUT> <RDMA OUT>: the fairness check: one way with the GPU on both ends, 16384 small messages, MoE at every size (best variant of each side), and why RDMA is slower (data in GPU against server memory). Medians of the runs, MoE of both GPUs too
import re,sys,glob,os,statistics as st,collections
L,R=sys.argv[1:3]; rd=lambda f: open(f,errors='replace').read(); md=lambda v: st.median(v) if v else float('nan')
def lat(pat,rx): 
    r=collections.defaultdict(list)
    for f in glob.glob(pat):
        for b,x in re.findall(rx,rd(f)): r[int(b)].append(float(x))
    return {b:md(v) for b,v in r.items()}
pp=lat(f'{L}/fpp_*.client.log',r'GPU <-> GPU +(\d+) B one-way us:.*?p50 ([\d.]+)'); q=r'ping-pong +(\d+) B: one way p50 +([\d.]+) us'; two=lat(f'{R}/rdma_flat2_*.gpu0.log',q); one=lat(f'{R}/rdma_flat1_*.gpu0.log',q)
print('one way, GPU on both ends, us\n'+f'{"":10s}{"Loom":>8s}{"RDMA, data + flag":>19s}{"RDMA, one write":>17s}{"Loom against the better":>25s}')
for b in sorted(set(pp)&set(two)): m=min(two[b],one.get(b,9e9)); print(f'{b:8d} B{pp[b]:8.2f}{two[b]:19.2f}{one.get(b,float("nan")):17.2f}{(1-pp[b]/m)*100:22.0f} %')
s=collections.defaultdict(list)
for f in glob.glob(f'{L}/fsm_from*.log'):
    for b,x in re.findall(r'in +(\d+) B copies.*?= ([\d.]+) GB/s',rd(f)): s[int(b),'L'].append(float(x))
for p in '148':
    for f in glob.glob(f'{R}/rdma_fsm{p}_*.gpu0.log'):
        for b,x in re.findall(r'messages of +(\d+) B, 16384 messages.*?= +([\d.]+) GB/s',rd(f)): s[int(b),p].append(float(x))
print('\n16384 messages, GB/s (million messages/s)\n'+f'{"":10s}{"Loom copy engine":>18s}{"RDMA 1 poster":>18s}{"4":>16s}{"8":>16s}')
for b in (64,256,1024,4096): print(f'{b:8d} B'+''.join(f'{md(s[b,k]):{w}.2f} ({md(s[b,k])*1e3/b:4.1f})' for k,w in (('L',11),('1',11),('4',9),('8',9))))
m=collections.defaultdict(dict); M=collections.defaultdict(list)
for O,k in ((L,'L'),(R,'R')):
    for f in glob.glob(f'{O}/moe_fair*.gpu?.log')+glob.glob(f'{O}/moe_xl*.gpu?.log')+glob.glob(f'{O}/rdma_fair*.gpu?.log')+glob.glob(f'{O}/rdma_xl*.gpu?.log'):
        v=re.match(r'(?:moe|rdma)_(\w+)_\d\.gpu',os.path.basename(f))[1]
        for T,d,c,e in re.findall(r'^ok .*?MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',rd(f),re.M): M[k,int(T),v.startswith('xl'),v].append(float(d)+float(c)+float(e))
print('\nMoE, whole round, us: best variant of each side\n'+f'{"tokens":>8s}{"Loom":>10s}  {"":10s}{"RDMA":>10s}  {"":10s}{"Loom":>8s}')
for x in (False,True):
    for T in sorted({k[1] for k in M if k[2]==x}):
        b={}
        for k in 'LR':
            c={v:md(l) for (kk,t,xx,v),l in M.items() if (kk,t,xx)==(k,T,x)}
            if c: w=min(c,key=c.get); b[k]=(c[w],w)
        if len(b)==2: print(f'{T:8d}{b["L"][0]:10.1f}  {b["L"][1]:10s}{b["R"][0]:10.1f}  {b["R"][1]:10s}{(b["L"][0]/b["R"][0]-1)*100:+7.0f} % time')
        elif b: print(f'{T:8d}', b)
print('\nwhy RDMA is slower: the data in the GPU / in the server\'s memory')
for n,t in (('hl2','data + flag'),('hl1','one write')):
    g,h=(lat(f'{R}/rdma_{n}h{v}_*.gpu0.log',q) for v in '01'); print(f'one way us, {t:12s}'+'  '.join(f'{b} B {g[b]:.2f} / {h.get(b,float("nan")):.2f}' for b in sorted(g)))
g,h=(lat(f'{R}/rdma_hst4h{v}_*.gpu0.log',r'messages of +(\d+) B, 64 MiB.*?= +([\d.]+) GB/s') for v in '01'); print('stream GB/s, 4 posters   '+'  '.join(f'{b} B {g[b]:.2f} / {h.get(b,float("nan")):.2f}' for b in sorted(g)))
for p in '48':
    g,h=(lat(f'{R}/rdma_hsm{p}h{v}_*.gpu0.log',r'messages of +(\d+) B, 16384 messages.*?= +([\d.]+) GB/s') for v in '01'); print(f'million messages/s, {p} posters '+'  '.join(f'{b} B {g[b]*1e3/b:.2f} / {h.get(b,float("nan"))*1e3/b:.2f}' for b in sorted(g))+(f'   = 8 reads of {8/(md([g[b]*1e3/b for b in g])):.2f} / {8/(md([h[b]*1e3/b for b in h])):.2f} us' if g and h else ''))
print('both ways GB/s           '+' / '.join(f'{md([float(x) for f in glob.glob(f"{R}/rdma_hbih{v}_*.gpu?.log") for x in re.findall(r"ok   bi both.*?= ([0-9.]+) GB/s",rd(f))]):.2f}' for v in '01'))
