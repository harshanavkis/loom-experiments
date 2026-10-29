#!/usr/bin/env python3
"""bc3 summary (2026-10-25): us per collective = per run the slowest rank, median over the timed runs; per variant and
round, then the mean of the rounds' medians. RDMA reference = hoststepf of 20261025_1451_coll3 (same statistic).
  python3 -I bc3_table.py <bc3 dir>"""
import glob, os, re, statistics, sys
D = sys.argv[1]
REF = os.path.expanduser('~/loom-experiments/e5_ptdma/20261025_1451_coll3')
RX = re.compile(r'^\s*run (\d+): ([0-9.]+) us per', re.M)


def point(prefix):
    runs = {}
    for f in glob.glob(prefix + '.r[0-9].log'):
        for k, v in RX.findall(open(f).read()):
            runs.setdefault(int(k), []).append(float(v))
    per = [max(v) for k, v in sorted(runs.items()) if len(v) == 3]
    return statistics.median(per) if len(per) >= 5 else None


VARS = ['cur', 'ioctl', 'step', 'ackst', 'stepackst', 'rootclara']
for c in ('bc', 'ag', 'a2a'):
    print(f'\n{c}   (us; rounds rd1 / rd2; RDMA = hoststepf 20261025_1451_coll3)')
    print(f'{"size":>6} ' + ' '.join(f'{v:>15}' for v in VARS) + f' {"RDMA":>8}')
    for s in (1024, 4096, 16384, 65536):
        cells = []
        for v in VARS:
            rr = []
            for rd in (1, 2):
                p = f'{D}/{v}_rd{rd}_{c}_{s}'
                x = point(p)
                if x is None:
                    x = point(f'{D}/{v}_rd{rd}_retry_{c}_{s}')
                rr.append(x)
            cells.append(' / '.join('-' if x is None else f'{x:.2f}' for x in rr) if any(rr) else '-')
        r = point(f'{REF}/hoststepf_{c}_{s}')
        print(f'{s // 1024:>5}K ' + ' '.join(f'{x:>15}' for x in cells) + f' {r if r is None else round(r, 2):>8}')
