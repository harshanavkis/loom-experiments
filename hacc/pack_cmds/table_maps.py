# python3 table_maps.py <OUT>: GPU stores 256 KiB..16 MiB sweep, cached (kfd) and uncached (uc) window, one shared buffer or a slice per wave (sl); median GB/s over the repeats (bytes / far side saw the flag)
import re,sys,glob,os,statistics as st,collections
O=sys.argv[1]; r=collections.defaultdict(list); bad=0
for f in sorted(glob.glob(f'{O}/store_map-*.gpu0.log')):
    n=os.path.basename(f)[10:-9]
    for l in open(f):
        m=re.match(r'(ok  |FAIL) +(\S+) +(\S+) +waves +(\d+) +width +(\d+):.*saw the flag (\d+) us\); wrong words (\d+)',l)
        if m: r[n if 'nt' not in n else n+' '+m[2],int(m[4]),int(m[5])].append(16777.216/int(m[6])); bad+=m[7]!='0'
print('cases',sum(map(len,r.values())),'bad',bad); names=sorted({k[0] for k in r}); ws=sorted({k[1] for k in r}); wd=sorted({k[2] for k in r})
print('%-16s'%'waves x bytes',''.join('%9s'%f'{w}x{d}' for w in ws for d in wd))
for n in names: print('%-16s'%n,''.join('%9s'%(f'{st.median(r[n,w,d]):.2f}' if (n,w,d) in r else '-') for w in ws for d in wd))
