import re, sys
def parse(path):
    d = {}
    for l in open(path, errors='replace'):
        m = re.match(r'^(stepfid|stepfidst)_2(?:_redo)? (\w+) (\d+) \[.*?\]: rank 0 \w+ \d+ B: ([\d.]+) .* rank 1 \w+ \d+ B: ([\d.]+)', l)
        if m and 'PASS' in l:
            d[(m.group(2), m.group(1), int(m.group(3)))] = max(float(m.group(4)), float(m.group(5)))
    return d
a, b = parse(sys.argv[1]), parse(sys.argv[2])
worst = []
for k in sorted(set(a) | set(b)):
    x, y = a.get(k), b.get(k)
    ch = (y - x) / x * 100 if x and y else None
    if ch is not None: worst.append((ch, k))
    print(f'{k[0]:4s} {k[1]:9s} {k[2]:>9} B  {x if x else "-":>9} {y if y else "-":>9} us  {"%+6.1f%%" % ch if ch is not None else ""}')
worst.sort()
print('fastest:', [(round(c, 1), k) for c, k in worst[:3]]); print('slowest:', [(round(c, 1), k) for c, k in worst[-4:]])
