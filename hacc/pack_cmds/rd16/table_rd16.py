# python3 table_rd16.py <rd16 folder> [old RDMA folder] [old Loom folder]: 8 open host reads / 16 / Loom, all of one booking, next to the runs of 12-24 and to what was predicted before the test (2026-12-25). Medians of the runs, in brackets the smallest and largest;
# then every setting of every run, as the programs printed them
import sys,re,glob,os,statistics as st,collections
H=os.path.expanduser('~/loom-experiments/hacc'); R=sys.argv[1]; OR=sys.argv[2] if len(sys.argv)>2 else H+'/20261224_2110_fair_rdma'; OL=sys.argv[3] if len(sys.argv)>3 else H+'/20261224_2015_final'
rd=lambda f: open(f,errors='replace').read()
def grab(O,pats,rx,key=int):
    r=collections.defaultdict(list)
    for p in pats.split():
        for f in glob.glob(f'{O}/{p}'):
            for b,x in re.findall(rx,rd(f),re.M): r[key(b)].append(float(x))
    return r
def small(O,h):      # million messages a second, best number of posting work-groups
    r={}
    for p in (4,8,16):
        for b,v in grab(O,f'rdma_sm{p}h{h}_*.gpu0.log',r'^ok .*?messages of +(\d+) B, 16384 messages.*?= +([\d.]+) GB/s').items():
            v=[x*1e3/b for x in v]
            if b not in r or st.median(v)>st.median(r[b]): r[b]=v
    return r
def moe(O,p):        # whole round, best variant
    m=collections.defaultdict(list); b={}
    for f in glob.glob(f'{O}/{p}_fair*.gpu?.log')+glob.glob(f'{O}/{p}_xl*.gpu?.log'):
        v=re.match(r'(?:moe|rdma)_(\w+)_\d\.gpu',os.path.basename(f))[1]
        for T,d,c,e in re.findall(r'^ok .*?MoE \w+ +(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',rd(f),re.M): m[int(T),v.startswith('xl'),v].append(float(d)+float(c)+float(e))
    for (T,x,v),l in m.items():
        k=(T,x)
        if k not in b or st.median(l)<st.median(b[k]): b[k]=l
    return b
def rdma(O):
    q=r'ping-pong +(\d+) B: one way p50 +([\d.]+) us'; a,b=grab(O,'rdma_flat2_*.gpu0.log',q),grab(O,'rdma_flat1_*.gpu0.log',q)
    s=r'messages of +(\d+) B, 64 MiB.*?= +([\d.]+) GB/s'; bi=r'^ok   bi (both) at once.*?= ([\d.]+) GB/s'
    return dict(lat={k:min((a[k],b.get(k,a[k])),key=st.median) for k in a},stream=grab(O,'rdma_hst4h0_*.gpu0.log',s),shost=grab(O,'rdma_hst4h1_*.gpu0.log',s),both=grab(O,'rdma_hbih0_*.gpu?.log',bi,str),bhost=grab(O,'rdma_hbih1_*.gpu?.log',bi,str),small=small(O,0),smhost=small(O,1),moe=moe(O,'rdma'))
def loom(O):
    sm={b:[x*1e3/b for x in v] for b,v in grab(O,'fsm_from*.log',r'^ok .*?stream \d+ MiB in +(\d+) B copies.*?= ([\d.]+) GB/s').items() if b<=1024}
    return dict(lat=grab(O,'fpp_*.client.log',r'GPU <-> GPU +(\d+) B one-way us:.*?p50 ([\d.]+)'),stream=grab(O,'vrv_from*.log',r'^ok   net, gpu .*?stream 64 MiB in +(\d+) B copies.*?= ([\d.]+) GB/s'),both=grab(O,'flow_*.r?.log',r'^ok   flow (both) at once.*?= ([\d.]+) GB/s',str),small=sm,moe=moe(O,'moe'))
A,B,L=rdma(R+'/rdma8'),rdma(R+'/rdma16'),loom(R+'/loom'); OA,OLo=rdma(OR),loom(OL); lold=not L['moe']
if lold: L=OLo
fm=lambda v,p: f'{st.median(v):.{p}f} ({min(v):.{p}f}-{max(v):.{p}f})' if v else '-'
P={'lat':'no change (one message under way); 64 KiB maybe less','stream':'UNKNOWN: up to 12.2 if the 8 reads were the limit, 10.5 if not','shost':'no change (wire)','both':'UNKNOWN, as the stream','bhost':'no change (wire)','small':'at most ~4.1 (posting ends there)','smhost':'no change','moe':'follows the stream'}
print('MEASURED. Median (smallest-largest). "8, 12-24" = the 8-read image on 12-24, the check that the day makes no difference.'+(' LOOM = THE RUNS OF 12-24, not of this booking.' if lold else ''))
def row(n,k,key,p,up):
    o,a,b,l=(x.get(k,{}).get(key,[]) for x in (OA,A,B,L)); m=[st.median(x) if x else None for x in (a,b,l)]
    d=f'{(m[1]/m[0]-1)*100:+.0f} %' if m[0] and m[1] else '-'; best=(max if up else min)([x for x in m[:2] if x],default=None); g=f'{(m[2]/best-1)*100:+.0f} %' if m[2] and best else '-'
    print(f'{n:34s}{(f"{st.median(o):.{p}f}" if o else "-"):>9s}{fm(a,p):>24s}{fm(b,p):>24s}{d:>8s}{fm(l,p):>24s}{g:>8s}')
print(f'{"":34s}{"8, 12-24":>9s}{"RDMA, 8 reads":>24s}{"RDMA, 16 reads":>24s}{"16 to 8":>8s}{"Loom":>24s}{"Loom to better RDMA":>21s}')
for t,k,keys,p,up,f in (('one way, us','lat',(64,4096,16384,65536),2,0,'{} B'),('stream out of the GPU, GB/s','stream',(4096,16384,65536,1048576),2,1,'messages of {} B'),('both ways, each way, GB/s','both',('both',),2,1,'512 MiB'),('small messages, million a second','small',(64,256,1024,2048),1,1,'{} B'),
        ('MoE, whole round, us','moe',tuple((T,False) for T in (16,32,64,128,256,512))+tuple((T,True) for T in (512,1024,2048,4096)),1,0,None),('data in the SERVER\'s memory: stream, GB/s','shost',(4096,16384,65536,1048576),2,1,'messages of {} B'),('  both ways','bhost',('both',),2,1,'512 MiB'),('  small messages, million a second','smhost',(64,256,1024,2048),1,1,'{} B')):
    print(f'{t}   [predicted: {P[k]}]')
    for key in keys: row('   '+(f.format(key) if f else f'{key[0]} tokens'+(' (area)' if key[1] else '')),k,key,p,up)
print('\nWERE THE 16 READS IN USE? Commands waiting in the card, highest fill of its queue in each run (16 posting work-groups; above ~14 = the card is the limit, 0-1 = the GPU\'s posting is)')
for h,n in ((0,'data in the GPU'),(1,'data in the server')):
    for b in (64,256,1024,2048,4096):
        print(f'   {n:20s}{b:5d} B'+''.join(f'   {t}: '+(' '.join(f'{int(x):2d}' for x in grab(f'{R}/{q}',f'rdma_sm16h{h}_*.gpu0.log',r'^ok .*?messages of +(\d+) B, 16384 messages.*?count up to (\d+)').get(b,[])) or '-') for q,t in (('rdma8',' 8 reads'),('rdma16','16 reads'))))
print('\nSETTINGS, as printed by the programs (GPU, card and port left out); number of logs')
for part in ('rdma8','rdma16','loom'):
    c=collections.Counter(); none=[]; land=collections.Counter(); unk=set()
    for f in sorted(glob.glob(f'{R}/{part}/*.log')):
        t=rd(f); u=re.search(r'^settings of (\w+) .*?default\):(.*)$',t,re.M); land.update(re.findall(r'LAND_CTL \(CSR 256\) = (\d+)',t)); unk.update(re.findall(r'^settings: .*',t,re.M))
        if u: c[u[1],' '.join(x for x in u[2].split() if not re.match(r'(GPU|LOOM_DEV|GPU_SEND|RX)=',x))]+=1
        elif re.search(r'^(ok|FAIL) .*(RDMA|MoE|GPU <->|stream|flow)',t,re.M): none.append(os.path.basename(f))
    print(f'{part}: LAND_CTL as read from the card: '+', '.join(f'{k} in {n} logs' for k,n in land.items())+f'; logs without settings: {len(none)} {none[:3]}; unknown variables: {sorted(unk) or "none"}')
    for (p,s),n in sorted(c.items()):
        g=[x.rstrip('*') for x in s.split() if x.endswith('*')]; d=[x for x in s.split() if not x.endswith('*')]; print(f'  {n:3d} x {p}: given {" ".join(g) or "nothing"} | default {" ".join(d)}')
x=[(p,k,b) for p in ('rdma8','rdma16','loom') for f in sorted(glob.glob(f'{R}/{p}/*.log')) for k in [os.path.basename(f)] for b in re.findall(r'^FAIL.*',rd(f),re.M)]
print(f'\nlines with FAIL: {len(x)}'); [print('  ',*i) for i in x[:10]]
