import re, sys, statistics as st
def parse(path):
    d = {}
    for l in open(path, errors='replace'):
        m = re.match(r'^(e1_loom_\d+) x \d+: landed ([\d. ]+)\| acked ([\d. ]+)\|', l)
        if m:
            la = [float(x) for x in m.group(2).split()][1:]; ac = [float(x) for x in m.group(3).split()][1:]
            d[m.group(1) + ' landed GB/s'] = st.median(la); d[m.group(1) + ' acked GB/s'] = st.median(ac); continue
        m = re.match(r'^(e2_\w+): .* p50 (\d+)', l)
        if m: d[m.group(1) + ' p50 ns'] = float(m.group(2)); continue
        m = re.match(r'^(e1_rdma_\w+) \(\d+ B\): .*receiver ack [\d.]+ us \(([\d.]+) GB/s\)', l)
        if m: d[m.group(1) + ' recv-ack GB/s'] = float(m.group(2)); continue
    return d
a, b = parse(sys.argv[1]), parse(sys.argv[2])
def key(k):
    m = re.search(r'_(\d+)', k); return (re.sub(r'_\d+', '', k), int(m.group(1)) if m else 0)
for k in sorted(set(a) | set(b), key=key):
    x, y = a.get(k), b.get(k)
    ch = f'{(y - x) / x * 100:+6.1f}%' if x and y else ''
    print(f'{k:42s} {x if x is not None else "-":>10} {y if y is not None else "-":>10} {ch}')
