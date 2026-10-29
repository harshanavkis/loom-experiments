#!/usr/bin/env python3
"""Read-ahead on vs off (run_rdprobe_ra_20261026.sh): per point the median time, GB/s, the head register's median
(PTDMA --flag), and the client's read-ahead counters per transfer. MEASURED.

    rdprobe_ab.py <run dir>
"""
import re
import sys
from pathlib import Path


def point(f):
    t = f.read_text(errors='replace')
    m = re.search(r'^(ok  |FAIL) (dma|cpu) (\d+) B x(\d+): median ([\d.]+) us, p10 ([\d.]+), p90 ([\d.]+), ([\d.]+) GB/s'
                  r'(?:; head register: median ([\d.]+) us)?', t, re.M)
    c = re.search(r'^counters \((\d+) transfers\): (.*)$', t, re.M)
    if not m:
        return None
    cnt = {}
    if c:
        n = int(c.group(1))
        for kv in c.group(2).split(', '):
            k, v = kv.rsplit(' ', 1)
            cnt[k] = int(v) / n
    return dict(ok=m.group(1).strip(), us=float(m.group(5)), p10=float(m.group(6)), p90=float(m.group(7)),
                gbs=float(m.group(8)), head=float(m.group(9)) if m.group(9) else None, cnt=cnt)


def main():
    run = Path(sys.argv[1])
    print(f'{"point":24} {"ok":4} {"median us":>10} {"p10":>9} {"p90":>9} {"GB/s":>7} {"head us":>8} '
          f'{"reads":>7} {"ra reads":>8} {"blocks":>7} {"gets":>7} {"slot wait":>9}   (per transfer)')
    for f in sorted(run.glob('*.client.log'), key=lambda p: (p.name.split('_')[0], int(re.findall(r'\d+', p.name)[0]), p.name)):
        r = point(f)
        name = f.name[:-len('.client.log')]
        if not r:
            print(f'{name:24} (no result)')
            continue
        c = r['cnt']
        print(f'{name:24} {r["ok"]:4} {r["us"]:10.2f} {r["p10"]:9.2f} {r["p90"]:9.2f} {r["gbs"]:7.3f} '
              f'{(r["head"] or float("nan")):8.2f} {c.get("reads", 0):7.1f} {c.get("read-ahead reads", 0):8.1f} '
              f'{c.get("blocks", 0):7.1f} {c.get("gets sent", 0):7.1f} {c.get("slot-wait cycles", 0):9.0f}')


if __name__ == '__main__':
    main()
