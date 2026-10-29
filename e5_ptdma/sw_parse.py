#!/usr/bin/env python3
# 2026-10-28: N8550 'show interface' snapshots (run_pairs_sw_20261028.sh switch_<tag>.txt) -> per-port counters; with two
# files prints the deltas (b - a). Counters are printed by the switch as hi/lo 32-bit words.
#   sw_parse.py <switch_a.txt> [<switch_b.txt>]
import re, sys

FIELDS = ['in_pkts', 'in_bytes', 'in_crc', 'in_discard', 'in_err', 'out_pkts', 'out_bytes', 'out_discard', 'out_err']
PORTMAP = {'1/0/12': 'amy', '1/0/11': 'clara', '1/0/9': 'rose'}

def hl(s):
    h, l = s.split('/')
    return (int(h) << 32) + int(l)

def parse(path):
    ports, cur, sect = {}, None, None
    for line in open(path, errors='replace'):
        m = re.match(r'\s*Interface 100gigaethernet(\S+) admin', line)
        if m:
            cur = ports.setdefault(m.group(1), {}); continue
        if cur is None:
            continue
        m = re.match(r'\s*(Input|Output):\s+(\d+/\d+) packets,\s+(\d+/\d+) bytes', line)
        if m:
            sect = 'in' if m.group(1) == 'Input' else 'out'
            cur[sect + '_pkts'], cur[sect + '_bytes'] = hl(m.group(2)), hl(m.group(3)); continue
        for name, key in (('CRC', 'crc'), ('Discard', 'discard'), ('Total Error', 'err')):
            m = re.search(name + r'\s*:\s*(\d+/\d+)', line)
            if m and sect:
                cur[sect + '_' + key] = hl(m.group(1))
    return ports

a = parse(sys.argv[1])
b = parse(sys.argv[2]) if len(sys.argv) > 2 else None
for p in sorted(a):
    row = a[p] if b is None else {k: b[p].get(k, 0) - a[p].get(k, 0) for k in FIELDS}
    print(f"{p:7s} {PORTMAP.get(p, '?'):5s} " + ' '.join(f"{k} {row.get(k, 0)}" for k in FIELDS))
