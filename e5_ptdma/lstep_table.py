#!/usr/bin/env python3
"""lstep summary (2026-10-25 night): Loom with once-per-step waits (stepfid; bc also stepfidst = ack by CPU store) vs the
paper's Loom (ptdmaackedfid, per-push waits) and RDMA registered (hoststepf), 2 and 3 ranks. us per collective = per run
the slowest rank, median of the 10 timed runs (table.py statistic); ratios = RDMA / Loom (computed), > 1: Loom faster.
  python3 -I lstep_table.py <lstep dir>"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import table as T
D = os.path.abspath(sys.argv[1])
E = os.path.dirname(D)
OLD = {2: f'{E}/20261025_1806_coll2f', 3: f'{E}/20261025_1451_coll3'}
SIZES = (1024, 4096, 16384, 65536, 262144, 1048576, 4194304, 16777216)


def med(d, v, c, s):
    x = T.first_runs([d], v + '_redo', c, s) or T.first_runs([d], v, c, s)   # a redo (after a loss) wins
    return T.median_ci(x)[0] if x else None


f = lambda x: '-' if x is None else (f'{x:.2f}' if x < 1000 else f'{x:.0f}')
q = lambda a, b: '-' if not a or not b else f'{a / b:.2f}'
for n in (2, 3):
    for c in ('ag', 'a2a', 'rs', 'ar_ring', 'bc'):
        bc = c == 'bc'
        print(f'\n{n} ranks {c}  (us; MEASURED)')
        print(f'{"size":>5} {"Loom old":>8} {"Loom step":>9}' + (f' {"step+st":>8}' if bc else '') + f' {"RDMA":>8} | RDMA/Loom: {"old":>5} {"step":>5}' + (f' {"st":>5}' if bc else ''))
        for s in SIZES:
            lo = med(OLD[n], 'ptdmaackedfid', c, s)
            ls = med(D, f'stepfid_{n}', c, s)
            lt = med(D, f'stepfidst_{n}', c, s) if bc else None
            r = med(OLD[n], 'hoststepf', c, s)
            sz = f'{s >> 10}K' if s < 1 << 20 else f'{s >> 20}M'
            print(f'{sz:>5} {f(lo):>8} {f(ls):>9}' + (f' {f(lt):>8}' if bc else '') + f' {f(r):>8} | {"":>10} {q(r, lo):>5} {q(r, ls):>5}' + (f' {q(r, lt):>5}' if bc else ''))
