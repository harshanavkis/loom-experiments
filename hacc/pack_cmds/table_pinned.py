import re,sys,glob,statistics as st,collections
r=collections.defaultdict(list); bad=n=0
for f in glob.glob(sys.argv[1]+'/store_pin*.gpu0.log'):
    node,on,_=re.search(r'store_pin(\d)-(on|off)-(\d)',f).groups()
    for l in open(f):
        m=re.match(r'(ok  |FAIL).*waves +(\d+) width +(\d+): .*saw the flag (\d+) us\); wrong words (\d+)',l)
        if m: n+=1; bad+=m[1]=='FAIL' or m[5]!='0'; r[node,int(m[2]),int(m[3]),on].append(16.777216e3/int(m[4]))
print('cases',n,'bad',bad)
for k in sorted({k[:3] for k in r},key=lambda k:(-int(k[0]),k[1],k[2])):
    a,b=r[k+('off',)],r[k+('on',)]
    if a and b: print(f'node {k[0]} waves {k[1]:3d} width {k[2]:2d} | off {st.median(a):.2f} ({min(a):.2f}-{max(a):.2f}) | on {st.median(b):.2f} ({min(b):.2f}-{max(b):.2f}) | {st.median(b)/st.median(a):.2f}x | n {len(a)}+{len(b)}')
