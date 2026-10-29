#!/usr/bin/env python3
"""E5 two-rank comparison (2026-10-19), all MEASURED: per collective and size, the slower rank's median us per collective.
   python3 table.py <ptdma session dir> [<acked session dir>]
   python3 table.py --session <dir> [<dir>...]     (run_coll2_session.sh / run_coll3.sh, controlled env, 10 timed runs: median + 95% CI per point)
Columns: Loom V80 / RDMA V80 (redo_20261019 morning sessions, RDMA read-ahead WINDOW), Loom PTDMA / RDMA host (the
ptdma session), and with an acked dir Loom PTDMA v2 (ptdma_q reads the head register only when the ring looks full),
Loom PTDMA acked / RDMA host acked / RDMA V80 acked. A point's log pair must both
say PASS; retries (.try2/.try3, *_retry) are used when the first attempt failed."""
import glob, os, re, sys

E = os.path.expanduser('~/loom-experiments')
MORN_L = f'{E}/redo_20261019/20261019_0914_loom_session'
MORN_R = f'{E}/redo_20261019/20261019_0839_rdma_session'
COLLS = ['ag', 'a2a', 'rs', 'ar_ring', 'ar_direct', 'bc']
SIZES = [1024, 4096, 16384, 65536, 262144, 1048576, 4194304, 16777216]
RX = re.compile(r'^(?:server|client|rank \d+) [a-z_0-9]+ \d+ B \(us per collective, \d+ runs, median \[min max\]\): ([\d.]+)', re.M)


def pair(prefix):
    """slower rank's median of the log pair <prefix>.r0.log / .r1.log, if both passed"""
    vals = []
    for r in ('r0', 'r1'):
        f = f'{prefix}.{r}.log'
        if not os.path.exists(f):
            return None
        t = open(f, errors='replace').read()
        if not re.search(r'(COLL|COLLN) PASS', t):
            return None
        m = RX.findall(t)
        if not m:
            return None
        vals.append(float(m[-1]))
    return max(vals)


def first(*prefixes):
    for p in prefixes:
        v = pair(p)
        if v is not None:
            return v
    return None


def cols(ptdma, acked, user=None):
    out = []
    for c in COLLS:
        for s in SIZES:
            row = {
                'Loom V80': pair(f'{MORN_L}/e5_loom_{c}_{s}'),
                'RDMA V80': pair(f'{MORN_R}/e5_rdma_{c}_{s}_ra6'),
                'Loom PTDMA': first(f'{ptdma}/loom_{c}_{s}', f'{ptdma}/loom_retry_{c}_{s}'),
                'RDMA host': first(f'{ptdma}/rdma_{c}_{s}', f'{ptdma}/rdma_{c}_{s}.try2', f'{ptdma}/rdma_{c}_{s}.try3'),
            }
            if acked:
                row['Loom PTDMA v2'] = first(f'{acked}/loom2_{c}_{s}', f'{acked}/loom2_retry_{c}_{s}')   # head read only when full
                row['Loom PTDMA ack'] = first(f'{acked}/loomack_{c}_{s}', f'{acked}/loomack_retry_{c}_{s}')
                row['RDMA host ack'] = first(f'{acked}/rdmaack_{c}_{s}', f'{acked}/rdmaack_try2_{c}_{s}', f'{acked}/rdmaack_try3_{c}_{s}')
                row['RDMA V80 ack'] = first(f'{acked}/rdmav80ack_{c}_{s}', f'{acked}/rdmav80ack_try2_{c}_{s}', f'{acked}/rdmav80ack_try3_{c}_{s}')
            if user:
                row['Loom user'] = first(f'{user}/user_{c}_{s}', f'{user}/user_retry_{c}_{s}')
                row['Loom user ack'] = first(f'{user}/useracked_{c}_{s}', f'{user}/useracked_retry_{c}_{s}')
            out.append((c, s, row))
    return out


def size(s):
    return f'{s >> 20}M' if s >= 1 << 20 else f'{s >> 10}K'


def main():
    ptdma = sys.argv[1]
    acked = sys.argv[2] if len(sys.argv) > 2 else None
    user = sys.argv[3] if len(sys.argv) > 3 else None    # e5_ptdma/<time>_user (ptdma_q user mode, 2026-10-19 16:41)
    rows = cols(ptdma, acked, user)
    keys = list(rows[0][2].keys())
    print('E5, two ranks, MEASURED, us per collective (slower rank, median of 5 runs); ratios = RDMA / Loom, same memory')
    hdr = f'{"coll":9s} {"size":>4s} ' + ' '.join(f'{k:>14s}' for k in keys) + '   V80 R/L  host R/L' + ('  hostack R/L' if acked else '')
    print(hdr)
    f = lambda v: f'{v:14.1f}' if v is not None else f'{"-":>14s}'
    q = lambda a, b: f'{a / b:8.2f}' if a and b else f'{"-":>8s}'
    for c, s, r in rows:
        line = f'{c:9s} {size(s):>4s} ' + ' '.join(f(r[k]) for k in keys)
        line += ' ' + q(r['RDMA V80'], r['Loom V80']) + '  ' + q(r['RDMA host'], r['Loom PTDMA'])
        if acked and user:
            line += '  ' + q(r['RDMA host ack'], r['Loom user ack']) + '    '
        elif acked:
            line += '  ' + q(r['RDMA host ack'], r['Loom PTDMA ack']) + '    '
        print(line)


# ---- --session (2026-10-19): every run's time, median + nonparametric 95% CI ----
RUN = re.compile(r'^ +run (\d+): ([\d.]+) us per ', re.M)
ENV = re.compile(r'^env \S+: governor (\S+) boost (\S+) smt (\S+) numa_balancing (\S+) dma_latency (\S+)', re.M)
LOOM_V = ['user', 'useracked', 'ptdma', 'ptdmaacked', 'ptdmaackedfid', 'ackst', 'ackst_acked', 'stamp', 'stamp_acked', 'v80']   # fid: flag in data (2026-10-25)
RDMA_V = ['host', 'hostacked', 'hoststaged', 'hoststep', 'hoststagedstep', 'hoststepf', 'hoststagedstepf', 'ra6', 'ra6acked']   # *f: flag in data + cmd guard (2026-10-25)   # *step: --acked-step (2026-10-24)   # hoststaged: --stage (2026-10-24)
LABEL = {'ptdmaackedfid': 'Loom PTDMA ack fid', 'hoststepf': 'RDMA step fid', 'hoststagedstepf': 'RDMA staged step fid', 'user': 'Loom PTDMA', 'useracked': 'Loom PTDMA ack', 'ptdma': 'Loom PTDMA', 'ptdmaacked': 'Loom PTDMA ack', 'ackst': 'bc (a)', 'ackst_acked': 'bc (a) ack',
         'stamp': 'bc (b)', 'stamp_acked': 'bc (b) ack', 'v80': 'Loom V80',
         'host': 'RDMA host', 'hostacked': 'RDMA host ack', 'hoststaged': 'RDMA staged ack', 'hoststep': 'RDMA ack/step', 'hoststagedstep': 'RDMA staged/step', 'ra6': 'RDMA V80', 'ra6acked': 'RDMA V80 ack'}


def runs(prefix, pass_rx=r'(COLL|COLLN) PASS'):
    """per timed run, the slowest rank's time (both ranks time the same run between barriers); None unless both passed
    and both logs carry a controlled-environment line"""
    per = []
    for r in ('r0', 'r1', 'r2'):     # r2: three-rank runs
        f = f'{prefix}.{r}.log'
        if not os.path.exists(f):
            if r == 'r2':
                break
            return None
        t = open(f, errors='replace').read()
        if not re.search(pass_rx, t):
            return None
        e = ENV.search(t)
        if not e or 'schedutil' in e.group(1) or e.group(2) != '0' or e.group(4) != '0' or e.group(5) != 'held0':
            return None
        per.append({int(i): float(v) for i, v in RUN.findall(t)})
    idx = sorted(set.intersection(*(set(p) for p in per)))
    return [max(p[i] for p in per) for i in idx] or None


def first_runs(ds, v, c, s):
    for d, p in ((d, p) for d in ds for p in (f'{d}/{v}_{c}_{s}', f'{d}/{v}_retry_{c}_{s}', f'{d}/{v}_try2_{c}_{s}', f'{d}/{v}_try3_{c}_{s}')):
        x = runs(p)
        if x:
            return x
    return None


def _unused(d, v, c, s):
    for p in (f'{d}/{v}_{c}_{s}', f'{d}/{v}_retry_{c}_{s}', f'{d}/{v}_try2_{c}_{s}', f'{d}/{v}_try3_{c}_{s}'):
        x = runs(p)
        if x:
            return x
    return None


def median_ci(x, conf=0.95):
    """median and the distribution-free CI of the median from order statistics (binomial(n, 1/2)): the widest
    symmetric pair [x_(j), x_(n+1-j)] with coverage >= conf (Hoefler & Belli SC'15; Le Boudec). n = 10: [x(2), x(9)], 97.9%"""
    from math import comb
    x = sorted(x)
    n = len(x)
    med = (x[(n - 1) // 2] + x[n // 2]) / 2
    j, cov = None, None
    for k in range(1, n // 2 + 1):
        c = 1 - 2 * sum(comb(n, i) for i in range(k)) / 2 ** n
        if c >= conf:
            j, cov = k, c
    if j is None:
        return med, None, None, None
    return med, x[j - 1], x[n - j], cov


def session(ds):   # one or more session dirs (e.g. the Loom and the RDMA half of a run); first match wins
    d = ' + '.join(ds)
    print(f'E5, MEASURED ({d}): us per collective = per run the slowest rank; median [95% CI of the median,')
    print('order statistics] over the timed runs; controlled env (bench_env on, cores 32-35 node 1); - = missing/failed')
    covs = set()
    for c in COLLS:
        vs = [v for v in LOOM_V + RDMA_V if (c == 'bc' or v not in ('ackst', 'ackst_acked', 'stamp', 'stamp_acked'))
              and any(glob.glob(f'{x}/{v}_{c}_*.r0.log') for x in ds)]
        if not vs:
            continue
        print(f'\n{c}')
        print(f'{"size":>4s} ' + ' '.join(f'{LABEL[v]:>20s}' for v in vs) + '   hostack/PTDMAack  staged/PTDMAack  step/PTDMA  stgstep/P  ra6/V80')
        for s in SIZES:
            cells, med = [], {}
            for v in vs:
                x = first_runs(ds, v, c, s)
                if not x:
                    cells.append(f'{"-":>20s}')
                    continue
                m, lo, hi, cov = median_ci(x)
                med[v] = m
                covs.add((len(x), cov))
                cells.append(f'{m:7.2f} [{lo:.2f} {hi:.2f}]'.rjust(20) if lo is not None else f'{m:7.2f} [n={len(x)}]'.rjust(20))
            q = lambda a, b: f'{med[a] / med[b]:6.2f}' if a in med and b in med else f'{"-":>6s}'
            la = 'useracked' if 'useracked' in med else 'ptdmaacked'
            print(f'{size(s):>4s} ' + ' '.join(cells) + f'   {q("hostacked", la):>16s}  {q("hoststaged", la):>15s}  {q("hoststep", la):>9s}  {q("hoststagedstep", la):>9s}  {q("ra6", "v80"):>7s}')
    print('\nCI coverage per run count: ' + ', '.join(f'n={n}: {c:.3f}' if c else f'n={n}: none' for n, c in sorted(covs, key=str)))
    print('ratios (computed from the measured medians): RDMA / Loom, > 1 = Loom faster')


if __name__ == '__main__':
    session(sys.argv[2:]) if sys.argv[1] == '--session' else main()
