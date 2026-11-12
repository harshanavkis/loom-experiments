#!/usr/bin/env python3
"""l3w32 summary (2026-11-01): Loom 3 ranks --window 32 on loom-switch-f6m (stepfid_3; bc also stepfidst_3) vs Loom 3 ranks
window 16 (10-25 lstep, loom-switch-stamp) and RDMA 3 ranks hoststepf on perf_rdma-f6m (10-31 coll3) and on the 10-25 w16
image (20261025_1451_coll3). us per collective = per run the slowest rank, median of the 10 timed runs (table.py statistic),
all MEASURED; RDMA/Loom = computed, > 1: Loom faster.
  python3 -I l3w32_table.py <l3w32 dir>"""
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import table as T
D = os.path.abspath(sys.argv[1])
E = os.path.dirname(D)
L16, R32, R16 = f'{E}/20261025_2152_lstep', f'{E}/20261031_1824_coll3', f'{E}/20261025_1451_coll3'
SIZES = (1024, 4096, 16384, 65536, 262144, 1048576, 4194304, 16777216)


def med(d, v, c, s):
    x = T.first_runs([d], v + '_redo', c, s) or T.first_runs([d], v, c, s)
    return T.median_ci(x)[0] if x else None


f = lambda x: '-' if x is None else (f'{x:.2f}' if x < 1000 else f'{x:.0f}')
q = lambda a, b: '-' if not a or not b else f'{a / b:.2f}'
for c in ('ag', 'a2a', 'rs', 'ar_ring', 'bc'):
    bc = c == 'bc'
    print(f'\n3 ranks {c}  (us per collective; MEASURED)')
    print(f'{"size":>8} {"Loom w16":>9} {"Loom w32":>9}' + (f' {"w32+st":>8}' if bc else '') + f' {"RDMA w16":>9} {"RDMA f6m":>9}'
          f' | w32/w16 Loom {"":>1} RDMA f6m/Loom w32' + ('  (st)' if bc else ''))
    for s in SIZES:
        l16, l32 = med(L16, 'stepfid_3', c, s), med(D, 'stepfid_3', c, s)
        lst = med(D, 'stepfidst_3', c, s) if bc else None
        r16, r32 = med(R16, 'hoststepf', c, s), med(R32, 'hoststepf', c, s)
        print(f'{s:>8} {f(l16):>9} {f(l32):>9}' + (f' {f(lst):>8}' if bc else '') + f' {f(r16):>9} {f(r32):>9}'
              f' | {q(l32, l16):>13} {q(r32, l32):>18}' + (f'  {q(r32, lst)}' if bc else ''))
