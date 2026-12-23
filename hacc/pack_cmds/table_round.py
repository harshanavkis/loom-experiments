import re,sys,glob,statistics as st
def rows(files,kind):
    r={}
    for f in files:
        for m in re.finditer(r'MoE (\S+)\s+(\d+) tokens.*?dispatch p50 +([\d.]+) us, combine +([\d.]+) us.*?experts ([\d.]+)',open(f,errors='replace').read()):
            if kind and m[1]!=kind: continue
            r.setdefault((m[1],int(m[2])),[]).append((float(m[3]),float(m[4]),float(m[5])))
    return r
for name,pat,kind in [a.split('::') for a in sys.argv[1:]]:
    fs=sorted(glob.glob(pat)); r=rows(fs,kind)
    for k in sorted(r,key=lambda x:(x[0],x[1])):
        v=r[k]; d,c,e=[st.median(x[i] for x in v) for i in range(3)]; w=st.median(sum(x) for x in v)
        print(f'{name:26s} {k[0]:7s} {k[1]:4d} tokens: dispatch {d:6.1f} combine {c:6.1f} = {st.median(x[0]+x[1] for x in v):6.1f} | experts {e:5.1f} | whole round {w:6.1f} us  (n={len(v)})')
