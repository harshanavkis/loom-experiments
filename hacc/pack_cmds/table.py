# python3 table.py <OUT>: PACK off / on per pattern, median rate up to the flag's arrival (not the check)
import re,sys,glob,statistics as st,collections
r=collections.defaultdict(list); bp={}
for f in glob.glob(sys.argv[1]+'/store_*.gpu0.log'):
    n=re.search(r'store_(.*)\.gpu0',f)[1]; on='on' in n.split('_')
    for l in open(f):
        m=re.match(r'(ok  |FAIL) (\S+) +(\S+) +waves +(\d+) width +(\d+): .*far side saw the flag (\d+) us\); wrong words (\d+).*\| +(\d+) B a packet',l)
        if m: k=(m[2],int(m[4]),int(m[5])); r[k,on].append(16*2**20/int(m[6])/1e3); bp[k,on]=int(m[8]); m[1]=='FAIL' and print('FAIL',f,l[:120])
print('map waves width | off GB/s (B/packet) | on GB/s (B/packet) | gain | runs')
for k in sorted({k for k,_ in r}):
    a,b=r[k,False],r[k,True]
    if a and b: print(f'{k[0]:3s} {k[1]:4d} {k[2]:4d}  | {st.median(a):5.2f} ({bp[k,False]:4d}) | {st.median(b):5.2f} ({bp[k,True]:4d}) | {st.median(b)/st.median(a):4.2f}x | {len(a)}+{len(b)}')
