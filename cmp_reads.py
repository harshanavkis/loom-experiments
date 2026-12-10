import re, sys, glob, statistics as st, os
def parse(d):
    r = {}
    for var in ['get', 'getnora']:
        vals = {}
        for f in sorted(glob.glob(f'{d}/loom_{var}_run*.client.log')):
            sec = None
            for l in open(f, errors='replace'):
                if l.startswith('latency'): sec = 'load lat'
                elif l.startswith('bulk'): sec = 'cpu loads'
                elif l.startswith('dma'): sec = 'ptdma'
                elif l.startswith('parallel'): sec = None
                m = re.match(r'\s+ok\s+(\d+) B(?: load)?: median\s+([\d.]+) us', l)
                if m and sec:
                    vals.setdefault((sec, int(m.group(1))), []).append(float(m.group(2)))
        for k, v in vals.items():
            if var == 'getnora' and k[0] != 'ptdma': continue
            r[(k[0] + (' ra-off' if var == 'getnora' else ''), k[1])] = st.median(v)
    for f in glob.glob(f'{d}/rdma_read_*_run*.client.log'):
        s = int(re.search(r'rdma_read_(\d+)_run', f).group(1))
        for l in open(f, errors='replace'):
            m = re.search(r'p50\s+([\d.]+)', l) or re.search(r'median\s+([\d.]+)', l)
            if m: r.setdefault(('rdma read', s, 'runs'), []).append(float(m.group(1)))
    for k in [k for k in r if len(k) == 3]:
        r[k[:2]] = st.median(r.pop(k))
    return r
a, b = parse(sys.argv[1]), parse(sys.argv[2])
for k in sorted(set(a) | set(b)):
    x, y = a.get(k), b.get(k)
    gb = f'{k[1] / y / 1000:7.3f} GB/s' if y else ''
    ch = f'{(y - x) / x * 100:+6.1f}%' if x and y else ''
    print(f'{k[0]:16s} {k[1]:>9} B {x if x else "-":>11} {y if y else "-":>11} us {ch:>8}  (c3 {gb})')
