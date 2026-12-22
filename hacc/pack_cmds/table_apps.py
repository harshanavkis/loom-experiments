import re,sys,glob,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(lambda: collections.defaultdict(list)); bad=0; cases=0
for p in ('off','on'):
    for f in sorted(glob.glob(f'{O}/rccl_{p}[123].rank0.log')):
        for l in open(f):
            m=re.match(r'(ok  |FAIL) (.*?) +(\d+) B: wrong values (\d+) in \d+ rounds; p50 ([\d.]+) us',l)
            if m: cases+=1; bad+=m[4]!='0'; r[m[2],int(m[3])][p].append(float(m[5]))
print('RCCL rank 0: cases',cases,'with wrong values',bad)
for k,v in r.items():
    if v['off'] and v['on']:
        a,b=st.median(v['off']),st.median(v['on']); print(f'{k[0]:22s} {k[1]:9d} B  off {a:9.1f} us ({min(v["off"]):.0f}-{max(v["off"]):.0f})  on {b:9.1f} us ({min(v["on"]):.0f}-{max(v["on"]):.0f})  off/on {a/b:4.2f}x' + (f'  {k[1]/a/1e3:5.2f} -> {k[1]/b/1e3:5.2f} GB/s' if k[1]>=262144 else ''))
