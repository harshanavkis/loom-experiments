#!/usr/bin/env python3
"""E1 / E2 / E4 with host memory on both systems (2026-10-19 controlled session, run_e124_session.sh), all MEASURED.
   python3 -I e124_table.py <e124 dir> [<bulk RDMA E2 dir>]
E2: one-way = round trip / 2, 4,000 samples per size: median [95% CI of the median, order statistics] and p99.
E1: same data, the sender's rate up to the receiver's ack (GB/s), runs 1..10 (run 0 = warm-up): median [95% CI].
E4: medians of 21 runs as printed by the tools (us); flag one-way = half the 0-token round trip of the same system."""
import math, os, re, sys


def mci(v, conf=0.95):
    """median and the distribution-free CI of the median (binomial order statistics; normal approximation for n > 60)"""
    v = sorted(v)
    n = len(v)
    med = (v[(n - 1) // 2] + v[n // 2]) / 2
    if n > 60:
        h = 1.96 * math.sqrt(n) / 2
        lo, hi = int(math.floor(n / 2 - h)), int(math.ceil(n / 2 + h))
        return med, v[max(lo, 0)], v[min(hi, n - 1)]
    best = None
    for k in range(1, n // 2 + 1):
        c = 1 - 2 * sum(math.comb(n, i) for i in range(k)) / 2 ** n
        if c >= conf:
            best = k
    return (med, v[best - 1], v[n - best]) if best else (med, None, None)


def samples(p):
    return [float(x) for x in open(p) if x.strip()] if os.path.exists(p) else []


def ok(prefix, word):
    return all(os.path.exists(f'{prefix}.{s}.log') and word in open(f'{prefix}.{s}.log').read() for s in ('server', 'client'))


def first(d, name, word):   # the passing attempt (retries are *_retry / *_try2 / *_try3)
    for suf in ('', '_retry', '_try2', '_try3'):
        p = f'{d}/{name}{suf}'
        if ok(p, word):
            return p
    return None


def main():
    d = sys.argv[1]
    b = sys.argv[2] if len(sys.argv) > 2 else None
    E2S = (0, 64, 256, 1024, 4096, 16384, 65536)
    print(f'E1/E2/E4, host memory, MEASURED ({d}{" + " + b if b else ""}); controlled env (bench_env on, cores 32-35 node 1)')
    print('\nE2 one-way latency, us: median [95% CI] p99')
    cols = (('Loom CPU stores', d, 'e2_stores_{s}', 'PINGPONG PASS'), ('Loom PTDMA', d, 'e2_ptdma_{s}', 'PINGPONG PASS'),
            ('RDMA 64 B writes', d, 'e2_rdma_{s}', 'RDMA PINGPONG PASS'))
    if b:
        cols += (('RDMA one write', b, 'e2_rdma_bulk_{s}', 'RDMA PINGPONG PASS'),)
    print(f'{"size":>6} ' + ' '.join(f'{c[0]:>30}' for c in cols))
    for s in E2S:
        cells = []
        for _, dd, pat, w in cols:
            p = first(dd, pat.format(s=s), w)
            v = samples(p + '.oneway_ns.txt') if p else []
            if len(v) < 100:
                cells.append(f'{"-":>30}'); continue
            m, lo, hi = mci([x / 1e3 for x in v])
            p99 = sorted(v)[int(0.99 * (len(v) - 1))] / 1e3
            cells.append(f'{m:7.2f} [{lo:.2f} {hi:.2f}] {p99:7.2f}'.rjust(30))
        print(f'{s:>6} ' + ' '.join(cells))
    print('\nE1 same data, GB/s to the receiver\'s ack (runs 1..10): median [95% CI]; Loom also landed (receiver clock)')
    print(f'{"size":>9} {"Loom PTDMA acked":>26} {"Loom landed":>26} {"RDMA acked":>26} {"RDMA landed":>26} {"RDMA/Loom acked":>16}')
    for s in (4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864):
        pl = first(d, f'e1_loom_{s}', 'G4 PASS')
        la = [float(x) for x in re.findall(r'ack back \S+ us after the first start \((\S+) GB/s', open(pl + '.client.log').read())][1:] if pl else []
        ll = [float(m) for m in re.findall(r'^(?:ok|FAIL) +copy \d+: .* after the first data \((\S+) GB/s\)', open(pl + '.server.log').read(), re.M)][1:] if pl else []
        pr = None
        for suf in ('', '_try2', '_try3'):
            q = f'{d}/e1_rdma_{s}{suf}'
            if os.path.exists(q + '.server.log') and 'LAND SERVER PASS' in open(q + '.server.log').read():
                pr = q; break
        ra = [float(x[1]) for x in re.findall(r'^ok +run (\d+): .* = (\S+) GB/s', open(pr + '.client.log').read(), re.M) if x[0] != '0'] if pr else []
        rl = [float(x[1]) for x in re.findall(r'^ok +run (\d+): .* = (\S+) GB/s', open(pr + '.server.log').read(), re.M) if x[0] != '0'] if pr else []
        f = lambda v: (lambda m, lo, hi: f'{m:6.2f} [{lo:.2f} {hi:.2f}]' if lo is not None else f'{m:6.2f}')(*mci(v)) if v else '-'
        q = f'{mci(ra)[0] / mci(la)[0]:.2f}' if la and ra else '-'
        print(f'{s:>9} {f(la):>26} {f(ll):>26} {f(ra):>26} {f(rl):>26} {q:>16}')
    print('\nE4 dispatch/combine, amy -> rose host memory, us, medians of 21 runs (MEASURED; delivered = ack back - flag one-way)')
    rx = re.compile(r'^(dispatch|combine) (\d+) tokens.*?\): (.*)$', re.M)
    def fields(p):
        m = rx.search(open(p).read()) if p else None
        return {k: float(v) for k, v in re.findall(r'(copies|signal issued|completions|ack back|engine done) ([0-9.]+) \[', m[3])} if m else None
    L = {}; R = {}
    for op, t in (('dispatch', 0), ('dispatch', 1), ('dispatch', 16), ('dispatch', 128), ('combine', 1), ('combine', 16), ('combine', 128)):
        p = first(d, f'e4_loom_{op}_t{t}', 'DISPATCH PASS')
        L[(op, t)] = fields(p + '.client.log' if p else None)
        for mode in ('ordered', 'flush'):
            p = first(d, f'e4_rdma_{op}_t{t}_{mode}', 'RDMA DISPATCH PASS')
            R[(op, t, mode)] = fields(p + '.client.log' if p else None)
    lf = L[('dispatch', 0)]['ack back'] / 2
    rf = R[('dispatch', 0, 'ordered')]['ack back'] / 2
    print(f'flag one-way (computed, half the 0-token round trip): Loom {lf:.2f}, RDMA {rf:.2f}')
    print(f'{"point":>13} | Loom: CPU free / engine done (source free) / delivered | RDMA ordered: issued / completions / delivered | RDMA flush: issued / delivered')
    for (op, t), l in L.items():
        if t == 0 or not l:
            continue
        o, fl = R[(op, t, 'ordered')], R[(op, t, 'flush')]
        print(f'{op + " " + str(t):>13} | {l["signal issued"]:8.2f} / {l["engine done"]:8.2f} / {l["ack back"] - lf:8.2f}'
              f' | {o["signal issued"]:8.2f} / {o["completions"]:8.2f} / {o["ack back"] - rf:8.2f}'
              f' | {fl["signal issued"]:8.2f} / {fl["ack back"] - rf:8.2f}')


if __name__ == '__main__':
    main()
