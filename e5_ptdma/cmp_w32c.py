#!/usr/bin/env python3
"""cmp_w32c.py <w32c session dir> [ranks 3|2]: RDMA hoststepf medians per collective and size (rank-0 median, us) on
window 16 (paper Fig 9 sessions), window 32 (perf_rdma-w32, 10-28 night) and the card cap (perf_rdma-w32c); FAIL if no PASS.
2026-10-28."""
import glob, os, re, sys
E = os.path.expanduser('~/loom-experiments/e5_ptdma')
new = sys.argv[1]; n = int(sys.argv[2]) if len(sys.argv) > 2 else 3
old = {3: ['20261025_1451_coll3', '20261028_0454_coll3'], 2: ['20261025_1806_coll2f', '20261028_0340_coll2f']}[n]
def med(d, c, s):
    best = None
    for t in ('', 'try2_', 'try3_', 'redo_'):
        fs = sorted(glob.glob(os.path.join(E, d, f'hoststepf_{t}{c}_{s}.r*.log'))) or sorted(glob.glob(os.path.join(E, d, f'hoststepf*_{t}{c}_{s}.r*.log')))
        if not fs: continue
        txt = ''.join(open(f, errors='replace').read() for f in fs)
        if 'PASS' not in txt or re.search(r'timed out|FAIL', txt, re.I): best = best or 'FAIL'; continue
        m = re.search(r'^rank 0 \w+ \d+ B[^:]*: ([0-9.]+)', open(fs[0], errors='replace').read(), re.M)
        return (float(m.group(1)) if m else 'PASS?')
    return best or '-'
print(f'{n} ranks, RDMA hoststepf, rank-0 median us: w16 (paper) | w32 | w32c (card cap); w32c vs w16')
for c in ('ag', 'a2a', 'rs', 'ar_ring', 'bc'):
    for s in (1024, 4096, 16384, 65536, 262144, 1048576, 4194304, 16777216):
        a, b, x = med(old[0], c, s), med(old[1], c, s), med(new, c, s)
        if x == '-': continue
        r = f'{(x / a - 1) * 100:+.1f}%' if isinstance(a, float) and isinstance(x, float) else ''
        print(f'{c:8s} {s:>9d}  {a!s:>8} | {b!s:>8} | {x!s:>8}  {r}')
