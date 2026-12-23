import re,sys,glob,statistics as st
O=sys.argv[1]
V=sys.argv[2].split(',')
F=['dispatch','combine','experts','handshake','gather','commands written','released','doorbell','first word here','last word','flag']
for T in ('32','128','512'):
    print(f'--- {T} tokens (median of runs x 2 GPUs, us)'); print(f'{"":12s}'+''.join(f'{f[:12]:>13s}' for f in F)+'   dispatch - doorbell')
    for v in V:
        r={f:[] for f in F}
        for f in sorted(glob.glob(f'{O}/moe_{v}_[0-9].gpu[01].log')):
            t=open(f).read()
            m=re.search(rf'Loom MoE \S+ +{T} tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',t); p=re.search(rf'phases \S+ +{T} .*',t)
            if not m or not p: continue
            r['dispatch'].append(float(m[1])); r['combine'].append(float(m[2])); r['experts'].append(float(m[3])); p=p[0]
            for k,n in (('handshake','handshake'),('gather','gather'),('commands written','commands written'),('released','released'),('doorbell','doorbell'),('first word here','first word here'),('last word','last word'),('flag','flag')):
                x=re.search(rf'{n} (-?[\d.]+)',p); r[k].append(float(x[1]) if x else -1)
        if r['dispatch']: print(f'{v:12s}'+''.join(f'{st.median(r[f]):13.1f}' for f in F)+f'   {st.median(r["dispatch"])-st.median(r["doorbell"]):.1f}   n={len(r["dispatch"])}')
