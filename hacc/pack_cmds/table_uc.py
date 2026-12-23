# python3 table_uc.py <OUT> [<OUT of the network card runs>]: RCCL over Loom, one column per variant (name before the last _k): per run the slower rank's p50 (a sender can be done before the data has arrived), median over the runs; GB/s or us
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; N=sys.argv[2] if len(sys.argv)>2 else None; r=collections.defaultdict(lambda: collections.defaultdict(list)); bad=collections.Counter(); runs=collections.Counter()
F=[(re.sub(r'_\d+$','',os.path.basename(f)[5:-10]),f) for f in sorted(glob.glob(f'{O}/rccl_*.rank0.log'))]
if N: F+=[('network card',f) for f in sorted(glob.glob(f'{N}/rccl_net[123].rank0.log'))]
for v,f in F:
    if v in ('uc_small','ucsoak'): continue
    runs[v]+=1
    one=collections.defaultdict(list)
    for g in (f,f.replace('rank0','rank1')):
        for l in open(g,errors='replace'):
            m=re.match(r'(ok  |FAIL) (.*?) +(\d+) B: wrong values (\d+) in \d+ rounds; p50 ([\d.]+) us',l)
            if m: one[m[2],int(m[3])].append((float(m[5]),m[4]!='0'))
    for k in one: r[k][v].append(max(x[0] for x in one[k])); bad[v]+=any(x[1] for x in one[k])
V=[v for v in ('cached_fenced','uc_fenced_flush','uc_fenced','uc_orig','uc_orig_packoff','cached_orig_mustfail','def','def_packoff','network card') if v in runs]
print('runs',dict(runs),'| cases with wrong values',{v:bad[v] for v in V}); print('%-22s %9s'%('','bytes'),''.join('%17s'%v[:16] for v in V))
for k in r:
    if k[1] in (4,1024,16384,262144,4194304,67108864): print('%-22s %9d '%k+''.join('%17s'%((f'{k[1]/st.median(r[k][v])/1e3:.2f} GB/s' if k[1]>=262144 else f'{st.median(r[k][v]):.1f} us') if r[k][v] else '-') for v in V))
