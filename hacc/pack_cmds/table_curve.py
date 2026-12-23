# python3 table_curve.py <OUT> [step in rows]: arrival curves of gpu_moe MOE_CURVE=1: GB/s between marks, by row block (64 KiB x step/8), per receiving GPU
import re,sys,glob,os
O=sys.argv[1]; S=int(sys.argv[2]) if len(sys.argv)>2 else 64
for f in sorted(glob.glob(f'{O}/moe_*.gpu?.log'),key=os.path.getmtime):
    t=open(f,errors='replace').read(); m=re.search(r'curve pack (\d+) \(row: us\):(.*)',t)
    if not m: continue
    p=[(int(a),float(b)) for a,b in (x.split(':') for x in m[2].split())]; q=[p[0]]+[x for x in p if x[0]%S==0]+([p[-1]] if p[-1][0]%S else []); fw=re.search(r'first word here ([\d.]+)',t)
    print('%-9s %s T%-4s first %5s |'%(os.path.basename(f)[4:-9],f[-8:-4],m[1],fw and fw[1]),' '.join('%4.1f'%((b[0]-a[0])*8.192/(b[1]-a[1])) if b[1]>a[1] else '  - ' for a,b in zip(q,q[1:])),'| last row at %.0f us'%q[-1][1])
