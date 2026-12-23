# python3 table_moefail.py <OUT> ...: the packed MoE runs (copy engine) by the setting of CSR 256: rounds finished (each GPU's log agrees) and failed runs. Bit 2 (4) = no counter writes for received data
import re,sys,glob,os,collections
R=collections.defaultdict(lambda:[0,0,0,[]]); SZ={'pack':1000,'hunt':5000,'new':5000,'old':5000}
for O in sys.argv[1:]:
    for f in sorted(glob.glob(f'{O}/moe_*.gpu0.log')):
        m=re.match(r'moe_(pack|hunt|new|old|vram|host|v12)_(?:l(\d+)_)?(\d+)\.gpu0',os.path.basename(f))
        if not m: continue
        s=m[2] or {'new':'12','old':'12','v12':'12','vram':'0','host':'0 ring in host mem'}[m[1]]; t=open(f,errors='replace').read(); ok='GPU MOE PASS' in t
        e=re.search(r'MOE_REPS=(\d+)',t); n=20000 if m[1] in ('vram','host','v12') else SZ[m[1]]
        good=len(re.findall(r'^ok   Loom MoE pack',t,re.M)); r=R[s]; r[0]+=1; r[1]+=ok; r[2]+=good*n
        if not ok: r[3].append(os.path.basename(f)[4:-9]+' ('+('GPU fault' if 'Memory access' in t else 'waited in vain')+' at '+(re.findall(r'^FAIL Loom MoE pack +(\d+)',t,re.M) or ['128'])[0]+' tokens)')
for s in sorted(R,key=lambda x:(int(x.split()[0]),x)):
    a=R[s]; print(f'LAND_CTL {s:20s} {a[1]:3d} good of {a[0]:3d} runs, {a[2]:7d} good rounds; failed: {", ".join(a[3]) or "-"}')
