#!/usr/bin/env python3
# Remote only: the programs of 12-25 (loom_old_*, rdma_old_*) against today's (*_new_*), run in turn: python3 -I table_oldnew.py <run folder>
import re, sys, glob, statistics as st, collections as c
D = c.defaultdict(list)
for f in (x for d in sys.argv[1:] for x in glob.glob(d + '/**/*.gpu?.log', recursive=True)):
    m = re.search(r'((?:loom|rdma)_(?:old|new))_(\d+)\.gpu(\d)\.log$', f)
    for l in open(f, errors='replace') if m else []:
        a = re.match(r'ok   (?:Loom|RDMA) MoE \w+ +(\d+) tokens a GPU .*dispatch p50 +([\d.]+) us, combine +([\d.]+) us, together +([\d.]+) us \(experts ([\d.]+).*wrong words 0', l)
        if a: D[m[1], int(a[1])].append(float(a[4]) + float(a[5]))
for s, t in sorted({(k[0][:4], k[1]) for k in D}): o, n = D[s + '_old', t], D[s + '_new', t]; print(s + ' %4d tokens: old %.1f (%.1f-%.1f, %d)  new %.1f (%.1f-%.1f, %d)  new/old %+.1f %%' % (t, st.median(o), min(o), max(o), len(o), st.median(n), min(n), max(n), len(n), 100 * (st.median(n) / st.median(o) - 1)))
