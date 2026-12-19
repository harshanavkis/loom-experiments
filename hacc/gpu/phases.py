#!/usr/bin/env python3
# phases.py <log>... : dispatch phases of gpu_moe / gpu_rdma moe (2026-12-19), the mean over the given logs of each GPU's p50, then the mean of the
# two GPUs (that cancels the head start one GPU gets from the ready handshake). Per T: gather, first / last word at the receiver, flag, dispatch, stream GB/s.
import re, sys, collections
P = re.compile(r"phases (\w+) +(\d+) .*sends (\d+) rows, gets (\d+)\): handshake ([\d.-]+) \| gather ([\d.-]+), (?:commands written ([\d.-]+), released ([\d.-]+), doorbell|data commands posted ([\d.-]+), flag posted) ([\d.-]+) \| other's first word here ([\d.-]+), last word ([\d.-]+), flag ([\d.-]+)")
acc = collections.defaultdict(list)
for f in sys.argv[1:]:
    g = 'gpu1' if 'gpu1' in f else 'gpu0'
    for line in open(f, errors='replace'):
        m = P.search(line)
        if not m: continue
        v, T, s, r = m.group(1), int(m.group(2)), int(m.group(3)), int(m.group(4))
        x = dict(gather=float(m.group(6)), submit=float(m.group(10)), first=float(m.group(11)), last=float(m.group(12)), flag=float(m.group(13)), gets=r)
        acc[(v, T, g)].append(x)
mean = lambda l: sum(l) / len(l) if l else float('nan')
for (v, T) in sorted({(k[0], k[1]) for k in acc}):
    side = [{k: mean([x[k] for x in acc[(v, T, g)]]) for k in ('gather', 'submit', 'first', 'last', 'flag', 'gets')} for g in ('gpu0', 'gpu1') if acc[(v, T, g)]]
    if len(side) < 2: continue
    rate = mean([s['gets'] * 8192 / (s['last'] - s['first']) / 1e3 for s in side])
    a = {k: mean([s[k] for s in side]) for k in side[0]}
    print(f"{v:6} T={T:3}: gather {a['gather']:6.1f}  submitted {a['submit']:6.1f}  first {a['first']:6.1f}  last {a['last']:6.1f}  flag {a['flag']:6.1f}  (flag-last {a['flag']-a['last']:.1f}, stream {a['last']-a['first']:.1f} us = {rate:.2f} GB/s each way; n={len(acc[(v,T,'gpu0')])})")
