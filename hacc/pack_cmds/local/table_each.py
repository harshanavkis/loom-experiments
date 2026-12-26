#!/usr/bin/env python3
# One write-back instead of many: <loom|rdma>_e1_<k> (before) against e0 (after), both-e1 / both-e0 (local plus remote), e0-p<n> (n storing work-groups / posters): python3 -I table_each.py <run folder> [...]
import re, sys, glob, statistics as st, collections as c
D = c.defaultdict(list); bad = n = 0
for f in (x for d in sys.argv[1:] for x in glob.glob(d + '/**/*.gpu?.log', recursive=True)):
    m = re.search(r'/(loom|rdma)_((?:both-)?e[01](?:-p\d+)?)_\d+\.gpu\d\.log$', f)
    if not m: continue
    n += 1; t = open(f, errors='replace').read(); bad += 'MOE PASS' not in t and 'RDMA moe PASS' not in t
    for a in re.finditer(r'^(ok  |FAIL) (?:Loom|RDMA) MoE \w+ +(\d+) tokens a GPU .*dispatch p50 +([\d.]+) us, combine +([\d.]+) us, together +([\d.]+) us \(experts ([\d.]+).*wrong words (\d+)', t, re.M):
        bad += int(a[7]) > 0; D[m[1], m[2], int(a[2])].append((float(a[5]) + float(a[6]), float(a[3]), float(a[4])))
T = sorted({k[2] for k in D}); print(f'{n} logs, failed or with wrong words: {bad}. Whole round, us, median over runs and both GPUs (lowest-highest)')
for s in ('loom', 'rdma'):
    V = sorted({k[1] for k in D if k[0] == s}, key=lambda v: (v.startswith('both'), 'p' in v, v[::-1] if 'p' not in v else v))
    for v in V: print('  %-4s %-9s' % (s, v), '  '.join('%d: %.1f (%.1f-%.1f)' % (t, st.median(x[0] for x in D[s, v, t]), min(x[0] for x in D[s, v, t]), max(x[0] for x in D[s, v, t])) for t in T if D[s, v, t]))
    for v in ('', 'both-'): print('  %-4s %sone write-back against many:' % (s, v), '  '.join('%d: %+.1f us (%+.1f %%), dispatch %+.1f' % (t, *(lambda a, b: (b[0] - a[0], 100 * (b[0] / a[0] - 1), b[1] - a[1]))(*[[st.median(x[i] for x in D[s, v + e, t]) for i in (0, 1)] for e in ('e1', 'e0')])) for t in T if D[s, v + 'e0', t] and D[s, v + 'e1', t]))
