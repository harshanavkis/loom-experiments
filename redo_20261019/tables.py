#!/usr/bin/env python3
"""2026-10-19 redo: results tables from the session logs (all MEASURED). Usage: tables.py RDMA_DIR LOOM_DIR E1_RDMA_DIR"""
import glob, os, re, statistics as st, sys
rd, ld, e1r = sys.argv[1], sys.argv[2], sys.argv[3]
def rd_lines(p):
    try: return open(p, errors='replace').read().splitlines()
    except FileNotFoundError: return []
def bm(v):
    return (max(v), st.median(v), len(v)) if v else (None, None, 0)
def f(x, d=2): return '-' if x is None else f'{x:.{d}f}'
SIZES = [4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864]
def sz(s): return f'{s//1048576}M' if s >= 1048576 else f'{s//1024}K'
# ---------------- E1 one way, same data, ack
def rdma_e1(src, dst, msg, ra):
    L = f'{e1r}/{src}_to_{dst}_{msg}' + (f'_ra{ra}' if src == 'v80' else '')
    land = [float(m.group(2)) for l in rd_lines(L + '.server.log') if (m := re.match(r'^(ok|FAIL) +run \d+: .* = ([0-9.]+) GB/s', l))]
    ack = [float(m.group(2)) for l in rd_lines(L + '.client.log') if (m := re.match(r'^(ok|FAIL) +run \d+: .* = ([0-9.]+) GB/s', l))]
    ok = any('LAND SERVER PASS' in l for l in rd_lines(L + '.server.log'))
    return land, ack, ok
def loom_e1(dst, size):
    L = f'{ld}/e1_loom_{dst}_{size}'
    s = rd_lines(L + '.server.log')
    if dst == 'host':
        land = [float(m.group(1)) for l in s if re.match(r'^(ok|FAIL) +copy', l) and (m := re.search(r'after the first data \(([0-9.]+) GB/s\)', l))]
    else:
        land = [float(m.group(1)) for l in s if (m := re.search(r'V80 W beats \+\d+, first [0-9.]+ us, last [0-9.]+ us \(([0-9.]+) GB/s\)', l))]
    ack = [float(m.group(1)) for l in rd_lines(L + '.client.log') if (m := re.search(r'ack back [0-9.]+ us after the first start \(([0-9.]+) GB/s', l))]
    ok = sum('G4 PASS' in l for l in rd_lines(L + '.server.log') + rd_lines(L + '.client.log')) == 2
    return land, ack, ok
print('E1 one way, same data per message (one m-byte V80 source re-sent, <=1024 msgs/run), MEASURED GB/s, best/median of n runs')
print('  landed = receiver clock (host: first->last word; V80: W-beat counter); acked = sender clock, first post -> receiver ack seen')
for dst in ['v80', 'host']:
    print(f'\n  rose V80 -> amy {dst}')
    print(f'  {"size":>5} | {"Loom landed":>13} {"Loom acked":>13} | {"RDMA landed":>13} {"RDMA acked":>13} ra | ra0 acked med / ra6 acked med')
    for s in SIZES:
        ll, la, lok = loom_e1(dst, s)
        best = None
        cand = {}
        for ra in (0, 6):
            rl, rk, rok = rdma_e1('v80', dst, s, ra)
            cand[ra] = (rl, rk, rok)
        def key(ra):
            rk = cand[ra][1]; return st.median(rk) if rk and cand[ra][2] else -1
        ra = max((0, 6), key=key)
        rl, rk, rok = cand[ra]
        lb, lm, ln = bm(ll); ab, am, an = bm(la); rb, rm, rn = bm(rl); kb, km, kn = bm(rk)
        print(f'  {sz(s):>5} | {f(lb)}/{f(lm)} n{ln:<2} {f(ab)}/{f(am)} n{an:<2}{"" if lok else " FAIL"} | {f(rb)}/{f(rm)} n{rn:<2} {f(kb)}/{f(km)} n{kn:<2} {ra}{"" if rok else " FAIL"} | {f(key(0))} / {f(key(6))}')
for s in (16777216, 67108864):   # 20-run recheck of the Loom V80 landing (10 runs at 64M had no stall-free run)
    L = f'{ld}/e1_loom_v80_{s}_r20'
    ll = [float(m.group(1)) for l in rd_lines(L + '.server.log') if (m := re.search(r'V80 W beats \+\d+, first [0-9.]+ us, last [0-9.]+ us \(([0-9.]+) GB/s\)', l))]
    la = [float(m.group(1)) for l in rd_lines(L + '.client.log') if (m := re.search(r'ack back [0-9.]+ us after the first start \(([0-9.]+) GB/s', l))]
    if ll: print(f'  Loom -> V80 {sz(s)} recheck, 20 runs: landed {f(bm(ll)[0])}/{f(bm(ll)[1])}, acked {f(bm(la)[0])}/{f(bm(la)[1])}, stall-free runs (>=12.1) {sum(x >= 12.1 for x in ll)}/{len(ll)}')
print('\n  RDMA host source (no V80 read): host->host and host->V80')
for dst in ['host', 'v80']:
    row = []
    for s in SIZES:
        rl, rk, rok = rdma_e1('host', dst, s, None)
        row.append(f'{sz(s)} {f(bm(rl)[0])}/{f(bm(rk)[1])}{"" if rok else "!"}')
    print(f'  host->{dst} (landed best / acked median): ' + '  '.join(row))
# ---------------- E1 bidir (16 MiB writes / copies, V80 source -> peer host)
print('\nE1 bidir, 16 MiB messages from V80 HBM into the peer host, MEASURED GB/s best/median (RDMA: 10 runs; Loom: regress 20261015_loom-ce-rawin medians)')
for ra in (0, 6):
    for mode in ('both', 'amy_only', 'rose_only'):
        L = f'{rd}/bidir_v80_ra{ra}_{mode}'
        ia = [float(m.group(2)) for l in rd_lines(L + '.server.log') if (m := re.match(r'^(ok|FAIL) +run \d+: incoming .* = ([0-9.]+) GB/s', l))]
        ir = [float(m.group(2)) for l in rd_lines(L + '.client.log') if (m := re.match(r'^(ok|FAIL) +run \d+: incoming .* = ([0-9.]+) GB/s', l))]
        oa = [float(m.group(2)) for l in rd_lines(L + '.server.log') if (m := re.match(r'^(ok|FAIL) +out run .* = ([0-9.]+) GB/s', l))]
        orr = [float(m.group(2)) for l in rd_lines(L + '.client.log') if (m := re.match(r'^(ok|FAIL) +out run .* = ([0-9.]+) GB/s', l))]
        ok = all(any('BIDIR DONE' in l for l in rd_lines(L + x)) for x in ('.server.log', '.client.log'))
        g = lambda v: f'{f(bm(v)[0])}/{f(bm(v)[1])}' if v else '-'
        print(f'  RDMA ra{ra} {mode:9}: into amy {g(ia)}  into rose {g(ir)} | acked out of amy {g(oa)}  out of rose {g(orr)}{"" if ok else "  FAIL"}')
# ---------------- E2
def pp(p):
    for l in rd_lines(p):
        m = re.match(r'^one-way (\d+) B \(ns, (\d+) samples\): .* p50 ([0-9]+) .* p99 ([0-9]+) ', l)
        if m: return int(m.group(2)), int(m.group(3)) / 1e3, int(m.group(4)) / 1e3
    return None
print('\nE2 one-way latency (us, MEASURED, half the round trip; p50 / p99, samples)')
print(f'  {"size":>6} | {"Loom CPU stores":>20} | {"RDMA 64B WRs sq32":>20} | {"Loom V80<->V80":>20}')
for s in (0, 64, 256, 1024, 4096, 16384, 65536):
    a = pp(f'{ld}/e2_loom_cpu_{s}.cli.log'); b = pp(f'{rd}/e2_rdma_chunk64_sq32_{s}.cli.log'); c = pp(f'{ld}/e2_loom_v80_{s}.cli.log')
    g = lambda x: f'{x[1]:.2f} / {x[2]:.2f} ({x[0]})' if x else '-'
    print(f'  {s:>6} | {g(a):>20} | {g(b):>20} | {g(c):>20}')
# ---------------- E4
def disp(p):
    for l in rd_lines(p):
        if re.match(r'^(dispatch|combine) \d+ tokens', l):
            d = {k: float(v) for k, v in re.findall(r'(copies|signal issued|completions|ack back) ([0-9.]+) \[', l)}
            return d
    return None
def passed(p, w): return any(w in l for l in rd_lines(p))
print('\nE4 dispatch/combine amy -> rose host memory (us, MEASURED medians of 21 runs). busy = sender done (Loom: signal issued;'
      ' RDMA ordered: completions collected; flush: signal issued after the completions); delivered = ack back - flag one-way'
      ' (half the 0-token ack round trip of the same system)')
pts = [('dispatch', 0), ('dispatch', 1), ('dispatch', 16), ('dispatch', 128), ('combine', 1), ('combine', 16), ('combine', 128)]
l0 = disp(f'{ld}/e4_loom_dispatch_t0.client.log'); lf = l0['ack back'] / 2 if l0 else None
def rfile(op, t, src, mode, ra=None): return f'{rd}/e4_{op}_t{t}_{src}' + (f'_ra{ra}' if ra is not None else '') + f'_{mode}.client.log'
def rflag(src, mode, ra=None):
    x = disp(rfile('dispatch', 0, src, mode, ra)); return x['ack back'] / 2 if x else None
print(f'  flag one-way (computed, half the 0-token round trip): Loom {f(lf)}; RDMA V80 ra0 ordered {f(rflag("v80","ordered",0))}, ra6 {f(rflag("v80","ordered",6))}; host ordered {f(rflag("host","ordered"))}')
print(f'  {"point":>13} | {"Loom busy/deliv":>16} | {"RDMA V80 ord busy/deliv ra":>27} | {"RDMA V80 flush":>16} | {"RDMA host ord":>16} | {"RDMA host flush":>16}')
for op, t in pts:
    if t == 0: continue
    lo = disp(f'{ld}/e4_loom_{op}_t{t}.client.log')
    lok = passed(f'{ld}/e4_loom_{op}_t{t}.client.log', 'DISPATCH PASS')
    cells = [f'{f(lo["signal issued"])}/{f(lo["ack back"] - lf)}' if lo else '-']
    for src, mode in (('v80', 'ordered'), ('v80', 'flush'), ('host', 'ordered'), ('host', 'flush')):
        if src == 'v80':
            c = {ra: disp(rfile(op, t, src, mode, ra)) for ra in (0, 6)}
            ra = min((0, 6), key=lambda r: c[r]['ack back'] if c[r] else 1e18)
            x = c[ra]; fl = rflag(src, 'ordered', ra)
        else:
            x = disp(rfile(op, t, src, mode)); fl = rflag(src, 'ordered'); ra = None
        if not x: cells.append('-'); continue
        busy = x['completions'] if mode == 'ordered' else x['signal issued']
        cells.append(f'{f(busy)}/{f(x["ack back"] - fl)}' + (f' ra{ra}' if ra is not None else ''))
    print(f'  {op+" "+str(t):>13} | {cells[0]:>16}{"" if lok else "!"} | {cells[1]:>27} | {cells[2]:>16} | {cells[3]:>16} | {cells[4]:>16}')
# ---------------- E5
def coll(p, who):
    for l in rd_lines(p):
        m = re.match(rf'^{who} [a-z_0-9]+ \d+ B .*median \[min max\]\): ([0-9.]+) \[([0-9.]+) ([0-9.]+)\]', l)
        if m: return float(m.group(1)), float(m.group(2))
    return None
print('\nE5 collectives at 2 ranks (us per collective, MEASURED, rank 0 median of 5 runs [min]); RDMA = better of ra0/ra6 by median')
print(f'  {"coll":>9} {"size":>5} | {"Loom":>16} | {"RDMA":>20} | RDMA/Loom')
for c in ('ag', 'a2a', 'rs', 'ar_ring', 'ar_direct', 'bc'):
    for s in (4096, 65536, 1048576, 16777216):
        lp = f'{ld}/e5_loom_{c}_{s}'
        lo = coll(lp + '.r0.log', 'server'); lok = passed(lp + '.r1.log', 'COLL PASS') and passed(lp + '.r0.log', 'COLL PASS')
        r = {ra: coll(f'{rd}/e5_rdma_{c}_{s}_ra{ra}.r0.log', 'server') for ra in (0, 6)}
        rok = {ra: passed(f'{rd}/e5_rdma_{c}_{s}_ra{ra}.r1.log', 'RDMA COLL PASS') and passed(f'{rd}/e5_rdma_{c}_{s}_ra{ra}.r0.log', 'RDMA COLL PASS') for ra in (0, 6)}
        ra = min((0, 6), key=lambda q: r[q][0] if r[q] and rok[q] else 1e18)
        x = r[ra] if rok[ra] else None
        print(f'  {c:>9} {sz(s):>5} | {(f(lo[0]) + " [" + f(lo[1]) + "]") if lo else "-":>16}{"" if lok else "!"} | {(f(x[0]) + " [" + f(x[1]) + "] ra" + str(ra)) if x else "FAIL":>20} | {f(x[0] / lo[0]) if x and lo else "-"}')
