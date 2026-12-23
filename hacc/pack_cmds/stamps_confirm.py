# python3 stamps_confirm.py <stamps_*.gz> ...: landing rate against completions a packet, in blocks of 32 landed packets (point 7 = first landing beat, 8 = landing completed)
import gzip,collections,statistics as st,bisect,sys
for f in sys.argv[1:]:
    P=collections.defaultdict(list)
    for l in gzip.open(f,'rt'):
        if l[0] not in '#p': a=l.split(); P[int(a[0])].append(int(a[2]))
    e,d=sorted(P[7]),sorted(P[8]); rows=[]
    for i in range(0,len(e)-32,32):
        a,b=e[i],e[i+32]
        if b-a<=32*400 and b>=d[0] and a<=d[-1]: rows.append((32*4096/((b-a)/250e6)/1e9,(bisect.bisect_left(d,b)-bisect.bisect_left(d,a))/32))
    print(f)
    for lo,hi in ((0,.05),(.05,.35),(.35,.65),(.65,.95),(.95,9)):
        x=[r for r,n in rows if lo<=n<hi]
        if x: print('   completions a packet %.2f-%.2f: %.1f GB/s (%.1f-%.1f), %d blocks'%(lo,hi,st.median(x),min(x),max(x),len(x)))
