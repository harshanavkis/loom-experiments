#!/usr/bin/env python3
# Local plus remote MoE: the tables of a run folder with loom_<paths>_<k>.gpu?.log and rdma_<paths>_<k>.gpu?.log (searched below it): python3 -I table_local.py <folder> [folder ...]
import re, sys, glob, statistics as st, collections as c
D = c.defaultdict(list); I = c.defaultdict(list); wrong = runs = 0; S = c.Counter()
for f in sorted(x for d in sys.argv[1:] for x in glob.glob(d + '/**/*.gpu?.log', recursive=True)):
    m = re.search(r'/(loom|rdma)_(remote|local|both|busy)_(\w+)\.gpu(\d)\.log$', f)
    if not m: continue
    s, p = m[1], m[2]; runs += 1; txt = open(f, errors='replace').read()
    for l in txt.splitlines():
        a = re.match(r'(ok  |FAIL) (?:Loom|RDMA) MoE \w+ +(\d+) tokens a GPU .*dispatch p50 +([\d.]+) us, combine +([\d.]+) us, together +([\d.]+) us \(experts ([\d.]+).*wrong words (\d+)', l)
        if a: wrong += int(a[7]) + (a[1] == 'FAIL'); D[s, p, int(a[2])].append((float(a[5]) + float(a[6]), float(a[3]), float(a[6]), float(a[4])))
        b = re.match(r'     paths \w+ \w+ +(\d+): remote (\d+) out .*neighbour (\d+) out (\d+) in, own (\d+) \| .* here after ([\d.]+) us \(mine out ([\d.]+)\) in dispatch, ([\d.]+) \(([\d.]+)\) in combine(?:; the remote flag after ([\d.]+), ([\d.]+))?', l)
        if b: I[s, p, int(b[1])].append((float(b[6]), float(b[8]), int(b[2]), int(b[3]), int(b[5]), b[10] and float(b[10]), b[11] and float(b[11])))
        if l.startswith('settings of'): S[s, p, ' '.join(x for x in l.split(':', 1)[1].split() if x.endswith('*') and not re.match(r'(GPU|LOOM_DEV)=', x))] += 1
OLD = {'loom': {16: 40.0, 32: 51.3, 64: 78.7, 128: 130.8, 256: 221.7, 512: 403.4}, 'rdma': {16: 45.7, 32: 59.8, 64: 89.8, 128: 151.8, 256: 259.5, 512: 473.5}}      # 12-25, README 3.22 (Loom: the store variant)
T = sorted({k[2] for k in D}); med = lambda v, i=0: st.median(x[i] for x in v); cell = lambda k: '%.1f (%.1f-%.1f)' % (med(D[k]), min(x[0] for x in D[k]), max(x[0] for x in D[k])) if D[k] else '-'
print(f'{runs} logs, wrong words or failed sizes: {wrong}. Whole round = dispatch + experts + combine, us, median over runs and both GPUs (lowest-highest). Two GPUs only: the other GPU is neighbour AND remote\n')
print('%7s | %-24s %-22s %-24s | %-24s %-22s %-24s | Loom against RDMA' % ('tokens', 'LOOM remote (12-25)', 'local', 'both', 'RDMA remote (12-25)', 'local', 'both'))
for t in T:
    r = lambda s: cell((s, 'remote', t)) + (' [%.1f]' % OLD[s][t] if t in OLD[s] else ''); d = [100 * (med(D['loom', p, t]) / med(D['rdma', p, t]) - 1) if D['loom', p, t] and D['rdma', p, t] else float('nan') for p in ('remote', 'local', 'both')]
    print('%7d | %-24s %-22s %-24s | %-24s %-22s %-24s | remote %+.0f %%, local %+.0f %%, both %+.0f %%' % (t, r('loom'), cell(('loom', 'local', t)), cell(('loom', 'both', t)), r('rdma'), cell(('rdma', 'local', t)), cell(('rdma', 'both', t)), *d))
print('\nParts of a round, median us: dispatch / experts / combine; neighbour / remote flag = its rows and flag are here (dispatch, combine; the first version of the programs did not print the remote flag); busy = both, every row for the neighbour stored 20 times, so the direct link stays busy')
for s in ('loom', 'rdma'):
    for p in ('remote', 'local', 'both', 'busy'):
        for t in T:
            v = D[s, p, t]; i = I[s, p, t]
            if v: print('  %-4s %-6s %4d: %6.1f / %4.1f / %6.1f%s' % (s, p, t, med(v, 1), med(v, 2), med(v, 3), ('   neighbour %5.1f, %5.1f' % (med(i, 0), med(i, 1)) + ('; remote flag %5.1f, %5.1f (%d logs)' % (med(q, 5), med(q, 6), len(q)) if p != 'local' and (q := [x for x in i if x[5] is not None]) else '')) if i else ''))
print('\nSettings given, as printed by the programs (logs)'); [print('  %3d x %s %s: %s' % (n, *k)) for k, n in sorted(S.items())]
