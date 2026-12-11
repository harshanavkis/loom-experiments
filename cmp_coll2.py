# cmp_coll2.py <old log> <new log> <third log>: 2-rank collective medians (max over ranks) per (label, coll, size); unlike
# cmp_coll.py it skips the "reduce N B: C calls" fields that build_red-era ce_colln prints before rs / ar_ring times
import re, sys
# per (label, coll, size): max over ranks of "rank k <coll> <size> B: <median us>" (the reduce-call lines are skipped)
def parse(path):
    d = {}
    for l in open(path, errors='replace'):
        m = re.match(r'^(\w+?)(?:_2)?(?:_redo)? (ag|a2a|rs|ar_ring|bc|shift) (\d+) \[', l)
        if not m or 'PASS' not in l: continue
        lab, c, s = m.group(1), m.group(2), int(m.group(3))
        v = [float(x) for x in re.findall(r'rank \d+ %s %d B: ([\d.]+)' % (c, s), l)]
        if v: d[(lab, c, s)] = max(v)
    return d
a, b, c3 = parse(sys.argv[1]), parse(sys.argv[2]), parse(sys.argv[3])
for k in sorted(set(a) & set(b)):
    x, y, z = a[k], b[k], c3.get(k)
    print(f'{k[0]:10s} {k[1]:8s} {k[2]:>9} B {x:9.2f} {y:9.2f} us {(y-x)/x*100:+6.1f}%   c3 {z if z else "-":>8} {(y-z)/z*100 if z else 0:+6.1f}%')
