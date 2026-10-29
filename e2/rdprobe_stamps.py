#!/usr/bin/env python3
"""Where a window read's time goes (2026-10-25): per point of run_rdprobe_20261025.sh, the client log (read_probe:
each transfer's host time and its start on amy's card time line) + both cards' stamps.

amy (reader) points: 1 get request posted, 2 its first beat to the stack, 5 first beat of an incoming packet (per get:
the data packet, then the 64 B completion). rose (responder): 5 incoming get request, 2 first beat of an outgoing
packet (data, then completion). Gets are answered in order, one data packet each (<= 4 KiB), so get m of the measured
transfers is amy's post m, amy's packets 2m (data) / 2m+1 (completion), and rose's request W+m and packets 2(W+m),
2(W+m)+1, W = rose's requests before the measured ones (warm-up). 4 ns cycles. On the read build (DESIGN.md 17)
a get is one packet (its end completes it): P = packets per get, from the counts (amy's packets / posts).

    rdprobe_stamps.py <run dir> [point ...]
"""
import re
import statistics as st
import sys
from pathlib import Path

NS = 4.0


def load_stamps(path):
    ev = {}
    cnt = []
    for line in open(path):
        if line.startswith('# stamps'):
            cnt = [int(x) for x in line.split('counts')[1].split()]
            continue
        f = line.split('\t')
        if len(f) != 3 or not f[0].isdigit():
            continue
        p, e, c = int(f[0]), int(f[1]), int(f[2])
        ev.setdefault(p, {})[e] = c
    # unwrap 32-bit cycle counts (events of a point are in time order)
    for p, d in ev.items():
        off, last = 0, None
        for e in sorted(d):
            c = d[e] + off
            if last is not None and c < last - (1 << 31):
                off += 1 << 32
                c += 1 << 32
            d[e] = c
            last = c
    return ev, cnt


def med(v):
    return st.median(v) if v else float('nan')


def point(run, name):
    cl = run / f'{name}.client.log'
    xs = []
    for line in open(cl):
        m = re.match(r'xfer (\d+) ([\d.]+)(?: head ([\d.]+))? start_cyc (\d+)', line)
        if m:
            xs.append((int(m.group(1)), float(m.group(2)), float(m.group(3) or 'nan'), int(m.group(4))))
    if not xs:
        return None
    a, acnt = load_stamps(run / f'{name}.stamps_amy.tsv')
    r, rcnt = load_stamps(run / f'{name}.stamps_rose.tsv')
    posts, pk = a.get(1, {}), a.get(5, {})
    W = rcnt[5] - acnt[1] if rcnt and acnt else 0
    P = max(1, round(acnt[5] / acnt[1])) if acnt and acnt[1] else 2
    rin, rout = r.get(5, {}), r.get(2, {})
    res = dict(host=[], head=[], first=[], last=[], tail=[], gets=[], infl=[], lat=[], srv=[], srvc=[], net=[],
               gap=[], span=[])
    starts = [x[3] for x in xs] + [float('inf')]
    pe = sorted(posts)
    for i, (k, us, hus, s0) in enumerate(xs):
        mine = [e for e in pe if starts[i] <= posts[e] < starts[i + 1]]
        if not mine:
            continue
        res['host'].append(us)
        res['head'].append(hus)
        res['gets'].append(len(mine))
        p = [posts[e] for e in mine]
        cmp_ = [pk.get(P * e + P - 1) for e in mine]
        dat = [pk.get(P * e) for e in mine]
        res['first'].append((p[0] - s0) * NS)
        if all(c is not None for c in cmp_):
            res['last'].append((cmp_[-1] - s0) * NS)
            res['tail'].append(us * 1e3 - (cmp_[-1] - s0) * NS)
            res['span'].append((cmp_[-1] - p[0]) * NS)
            evs = sorted([(t, 1) for t in p] + [(t, -1) for t in cmp_])
            cur = mx = 0
            for _, d in evs:
                cur += d
                mx = max(mx, cur)
            res['infl'].append(mx)
            for e, pp, cc, dd in zip(mine, p, cmp_, dat):
                res['lat'].append((cc - pp) * NS)
                j = W + e
                ra, rd, rc = rin.get(j), rout.get(P * j), rout.get(P * j + P - 1)
                if None not in (ra, rd, rc) and dd is not None:
                    res['srv'].append((rd - ra) * NS)
                    res['srvc'].append((rc - rd) * NS)
                    res['net'].append((dd - pp) * NS - (rd - ra) * NS)
        res['gap'] += [(y - x) * NS for x, y in zip(p, p[1:])]
    return res


def main():
    run = Path(sys.argv[1])
    names = sys.argv[2:] or sorted({p.name[:-len('.client.log')] for p in run.glob('*.client.log')},
                                    key=lambda n: (n.split('_')[0], int(re.findall(r'\d+', n)[0]), n))
    print(f'{"point":22} {"host us":>8} {"head us":>8} {"gets":>5} {"1st post":>8} {"last cmp":>8} {"tail":>6} '
          f'{"max in fl":>9} {"get lat":>7} {"srv rd":>6} {"srv cmp":>7} {"net":>6} {"post gap":>8}   (ns unless us)')
    for n in names:
        try:
            r = point(run, n)
        except (FileNotFoundError, IndexError, KeyError) as e:
            print(f'{n:22} (no data: {e})')
            continue
        if not r or not r['host']:
            print(f'{n:22} (no transfers)')
            continue
        print(f'{n:22} {med(r["host"]):8.2f} {med(r["head"]):8.2f} {med(r["gets"]):5.0f} {med(r["first"]):8.0f} '
              f'{med(r["last"]):8.0f} {med(r["tail"]):6.0f} {max(r["infl"]) if r["infl"] else 0:9d} {med(r["lat"]):7.0f} '
              f'{med(r["srv"]):6.0f} {med(r["srvc"]):7.0f} {med(r["net"]):6.0f} {med(r["gap"]):8.0f}')


if __name__ == '__main__':
    main()
