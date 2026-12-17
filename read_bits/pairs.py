# pairs.py <place file>...: registers that cross dies directly (sending register LAGUNA TX_REGn at XxYy, receiving RX_REGn at XxY(y +- 120))
import sys,re
for f in sys.argv[1:]:
    tx,rx={},{}
    for l in open(f):
        if 'LAGUNA' not in l: continue
        a=l.split(); m=re.match(r'LAGUNA_X(\d+)Y(\d+)',a[1]); b=a[2].split('.')[1]; k=(int(m[1]),int(m[2]),b[-1])
        (tx if b.startswith('TX') else rx)[k]=a
    p=[(tx[k],rx[(k[0],k[1]+d,k[2])]) for k in tx for d in (120,-120) if (k[0],k[1]+d,k[2]) in rx]
    print(f.split('/')[-2],'send',len(tx),'receive',len(rx),'direct crossings',len(p))
    for t,r in p: print('   ',t[0][-75:],t[1],'->',r[0][-75:],r[1], '' if len(t)<4 else f'clock {t[3]} -> {r[3]}')
