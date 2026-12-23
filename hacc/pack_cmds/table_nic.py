# python3 table_nic.py: RCCL over the server's network card in four settings (20261223_0946_nic_best) against RCCL over Loom with its defaults; per run the slower rank's p50, median (lowest-highest) over the runs
import os,re,glob,statistics as st,collections
B=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))+'/'; r=collections.defaultdict(lambda: collections.defaultdict(list)); nr=collections.Counter(); bad=collections.Counter()
S={'direct 1ch':'20261223_0946_nic_best/rccl_direct1ch_?','direct def':'20261223_0946_nic_best/rccl_directdef_?','copy 1ch':'20261223_0946_nic_best/rccl_copy1ch_?','copy def':'20261223_0946_nic_best/rccl_copydef_?','copy morning':'20261223_0747_fastwr2/rccl_net[123]','LOOM default':'20261223_0927_default/rccl_def_[123]'}
def rd(f):
    d={}
    for l in open(f,errors='replace'):
        m=re.match(r'(ok  |FAIL) (.*?) +(\d+) B: wrong values (\d+) in \d+ rounds; p50 ([\d.]+) us',l)
        if m: d[m[2],int(m[3])]=(float(m[5]),m[4]!='0')
    return d
for v,g in S.items():
    for f in sorted(glob.glob(B+g+'.rank0.log')):
        a,b=rd(f),rd(f.replace('rank0','rank1'))
        if len(a)<84 or len(b)<84: print('incomplete',f[-30:],len(a),len(b)); continue
        nr[v]+=1
        for k in a: r[k][v].append(max(a[k][0],b[k][0])); bad[v]+=a[k][1]+b[k][1]
print('runs',dict(nr),'wrong',dict(bad)); print('%-30s'%'',''.join('%22s'%v for v in S))
for k in r:
    if k[1] in (4,16384,262144,4194304,67108864) and 'int' not in k[0]:
        o='%-20s %9d'%k
        for v in S:
            x=r[k][v]; g=k[1]>=262144
            y=sorted((k[1]/t/1e3 if g else t) for t in x)
            o+='%22s'%(('%.2f (%.2f-%.2f)'%(st.median(y),y[0],y[-1]) if g else '%.0f us (%.0f-%.0f)'%(st.median(y),y[0],y[-1])) if y else '-')
        print(o)
