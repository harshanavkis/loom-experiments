#!/usr/bin/env python3
"""Per-stage breakdown of one 8 B message from the vFPGA stamps (run_stamps_20261022.sh on the stamp images, Coyote c9112aca).
Per point and host the dump holds the last 4,096 events (cycles since the arm, 250 MHz = 4 ns, 32 bits, unwrapped here):
  0 data in (Loom: first W beat of a uwin burst; perf_rdma: first beat back from the shell's host read of the payload)
  1 Loom's rdma request posted   2 first beat to the stack   3 remote ACK   4 rq_wr   5 first beat from the stack
  6 landing write posted   7 first landing beat out   8 landing write completed (local)
Per host the events are chained by time: a SEND anchored at its first beat to the stack (2; the 0/1 before it, the ACK 3
after it), a RECEIVE anchored at its rq_wr (4; 5, 6, 7, 8 after it). Rounds: the client's send + the receive after it, the
server's receive + the send after it; client and server rounds are paired from the end of the rings (offset checked).
Quantities per run = median over its rounds; reported = median over the runs (min-max of the run medians), in ns:
  MEASURED (on the card)  send: data in -> post -> first beat to stack (-> remote ACK); receive: rq_wr -> first beat from the
                          stack -> landing write posted -> first landing beat (-> landing completed); both directions averaged
  MEASURED (host)         one-way = the client's round trip / 2 (pingpong --out samples), CPU store / post time (client log)
  COMPUTED                network one way = ((A_rx - A_tx) - (B_tx - B_rx)) / 2 (A = client, B = server, tx = first beat to
                          the stack, rx = rq_wr): both RoCE stacks, CMAC, wire and switch, the two directions assumed equal;
                          PCIe + CPU = one-way - send (data in -> to stack) - network - receive (rq_wr -> first landing beat),
                          per round (one residual: CPU stores / post, the PCIe write to the card or RDMA's doorbell + WQE +
                          payload read, the landing's PCIe write to host memory, the CPU's poll)
Variants without both chains on both cards (rdma_read: the READ request and its response bypass the vFPGA's send side on
the requester) get the per-host chain stages only.
  stamps_breakdown.py <session dir> [client host, default rose]
  -> <dir>/stamps_breakdown.tsv (every quantity) + <dir>/stamps_stages.tsv (plot_strips.py panel_stages format) + stdout"""
import bisect, glob, os, re, statistics as S, sys

NS = 4.0                                    # aclk 250 MHz
d = sys.argv[1]
CLIENT = sys.argv[2] if len(sys.argv) > 2 else 'rose'
NP = 9


def load(f):
    """point -> cycles in event order (unwrapped), or None if the file is not a stamp dump."""
    ev = {p: [] for p in range(NP)}
    ok = False
    for line in open(f):
        if line.startswith('# stamps:'):
            ok = True
        if not line[:1].isdigit():
            continue
        p, e, c = (int(x) for x in line.split())
        ev[p].append((e, c))
    if not ok:
        return None
    out = {}
    for p, v in ev.items():
        v.sort()
        t, base, prev = [], 0, -1
        for _, c in v:
            if c < prev:
                base += 1 << 32
            prev = c
            t.append(base + c)
        out[p] = t
    return out


def last_in(t, lo, hi):          # last time in (lo, hi]
    i = bisect.bisect_right(t, hi) - 1
    return t[i] if i >= 0 and t[i] > lo else None


def first_in(t, lo, hi):         # first time in [lo, hi)
    i = bisect.bisect_left(t, lo)
    return t[i] if i < len(t) and t[i] < hi else None


INF = float('inf')


def sends(ev):
    a = ev[2]
    r = []
    for i, t2 in enumerate(a):
        lo = a[i - 1] if i else -INF
        hi = a[i + 1] if i + 1 < len(a) else INF
        r.append({2: t2, 0: last_in(ev[0], lo, t2), 1: last_in(ev[1], lo, t2), 3: first_in(ev[3], t2, hi)})
    return r


def receives(ev):
    a = ev[4]
    r = []
    for i, t4 in enumerate(a):
        hi = a[i + 1] if i + 1 < len(a) else INF
        x = {4: t4, 5: first_in(ev[5], t4, hi)}
        x[6] = first_in(ev[6], t4, hi)      # perf_rdma posts the landing write at rq_wr, before the payload; Loom after it
        x[7] = first_in(ev[7], x[6], hi) if x[6] is not None else None
        x[8] = first_in(ev[8], x[6], hi) if x[6] is not None else None
        r.append(x)
    return r


def dt(x, a, b):
    return (x[b] - x[a]) * NS if x.get(a) is not None and x.get(b) is not None else None


SEND = [('send: data in -> post', 0, 1), ('send: post -> first beat to stack', 1, 2),
        ('send: data in -> first beat to stack', 0, 2), ('send: first beat to stack -> remote ACK', 2, 3)]
RECV = [('receive: rq_wr -> first beat from stack', 4, 5), ('receive: rq_wr -> landing write posted', 4, 6),
        ('receive: first beat from stack -> landing write posted', 5, 6),
        ('receive: landing write posted -> first landing beat', 6, 7), ('receive: rq_wr -> first landing beat', 4, 7),
        ('receive: landing write posted -> landing completed', 6, 8)]


def med(v):
    v = [x for x in v if x is not None]
    return S.median(v) if v else None


def host_samples(prefix):
    for suf in ('.oneway_ns.txt', '.samples_ns.txt'):
        f = prefix + suf
        if os.path.exists(f):
            try:
                return [float(x) for x in open(f).read().split()]
            except ValueError:
                return []
    return []


def client_p50(prefix, key):
    f = prefix + '.client.log'
    if not os.path.exists(f):
        return None
    m = re.search(key + r'[^\n]*?p50 (\d+)', open(f).read(), re.M)
    return float(m.group(1)) if m else None


def one_run(prefix, hosts):
    """quantity -> per-run median (ns) + notes."""
    ev = {}
    for h in hosts:
        f = f'{prefix}.stamps_{h}.tsv'
        ev[h] = load(f) if os.path.exists(f) else None
        if ev[h] is None:
            return None, f'no stamp dump for {h}'
    server = [h for h in hosts if h != CLIENT][0]
    q, notes = {}, []
    notes.append('events ' + ' '.join(f'{h}:' + ','.join(str(len(ev[h][p])) for p in range(NP)) for h in hosts))
    sd = {h: sends(ev[h]) for h in hosts}
    rv = {h: receives(ev[h]) for h in hosts}
    for h in hosts:      # per-host chain stages
        for name, a, b in SEND:
            q[f'{name} [{h}]'] = med(dt(x, a, b) for x in sd[h])
        for name, a, b in RECV:
            q[f'{name} [{h}]'] = med(dt(x, a, b) for x in rv[h])
    for name, *_ in SEND + RECV:   # both directions
        v = [q[f'{name} [{h}]'] for h in hosts if q[f'{name} [{h}]'] is not None]
        q[name] = S.mean(v) if len(v) == len(hosts) else None
    A, B = CLIENT, server
    if not (sd[A] and rv[A] and sd[B] and rv[B]):
        return q, '; '.join(notes + ['no send + receive on both cards: per-host stages only'])
    ra = []                          # client: send, then the receive before its next send
    rt = [x[4] for x in rv[A]]
    for i, s in enumerate(sd[A]):
        hi = sd[A][i + 1][2] if i + 1 < len(sd[A]) else INF
        j = bisect.bisect_right(rt, s[2])
        if j < len(rt) and rt[j] < hi:
            ra.append((s, rv[A][j]))
    rb = []                          # server: receive, then the send before its next receive
    st = [x[2] for x in sd[B]]
    for i, r in enumerate(rv[B]):
        hi = rv[B][i + 1][4] if i + 1 < len(rv[B]) else INF
        j = bisect.bisect_left(st, r[4])
        if j < len(st) and st[j] < hi:
            rb.append((r, sd[B][j]))
    best = None
    for off in range(-3, 4):         # pair from the end; pick the offset that makes every round consistent
        n = min(len(ra), len(rb) - off) if off >= 0 else min(len(ra) + off, len(rb))
        if n < 100:
            continue
        net = []
        for k in range(n):
            (sa, rxa) = ra[len(ra) - 1 - k - (0 if off >= 0 else -off)]
            (rxb, sb) = rb[len(rb) - 1 - k - (off if off >= 0 else 0)]
            net.append(((rxa[4] - sa[2]) - (sb[2] - rxb[4])) / 2 * NS)
        bad = sum(1 for x in net if x <= 0)
        nv = sorted(net)
        spread = nv[int(0.9 * len(nv))] - nv[int(0.1 * len(nv))]
        key = (bad, spread, abs(off))
        if best is None or key < best[0]:
            best = (key, off, n)
    if best is None:
        return q, '; '.join(notes + ['too few paired rounds'])
    (bad, spread, _), off, n = best
    notes.append(f'rounds paired {n} (client {len(ra)}, server {len(rb)}, offset {off}, non-positive network {bad})')
    hs = host_samples(prefix)
    net, rtt, turn, resid, ow = [], [], [], [], []
    for k in range(n):
        (sa, rxa) = ra[len(ra) - 1 - k - (0 if off >= 0 else -off)]
        (rxb, sb) = rb[len(rb) - 1 - k - (off if off >= 0 else 0)]
        x = ((rxa[4] - sa[2]) - (sb[2] - rxb[4])) / 2 * NS
        net.append(x)
        rtt.append((rxa[4] - sa[2]) * NS)
        turn.append((sb[2] - rxb[4]) * NS)
        if k < len(hs):              # host sample of the same round (both from the end)
            parts = [dt(sa, 0, 2), dt(sb, 0, 2), dt(rxa, 4, 7), dt(rxb, 4, 7)]
            if None not in parts:
                ow.append(hs[len(hs) - 1 - k])
                resid.append(hs[len(hs) - 1 - k] - (parts[0] + parts[1]) / 2 - x - (parts[2] + parts[3]) / 2)
    q['network one way (A_rx - A_tx - (B_tx - B_rx)) / 2'] = med(net)
    q['client card: first beat to stack -> rq_wr of the answer'] = med(rtt)
    q['server card: rq_wr -> first beat to stack of the answer'] = med(turn)
    q['one-way (host, client round trip / 2)'] = med(hs) if hs else None
    q['one-way (host), rounds paired with stamps'] = med(ow)
    q['PCIe + CPU (residual, per round)'] = med(resid)
    q['CPU store / post time (host)'] = client_p50(prefix, r'^post 0 B')
    return q, '; '.join(notes)


LABEL = {'network': 'computed', 'PCIe + CPU': 'computed', 'one-way': 'measured (host)', 'CPU store': 'measured (host)'}


def label(name):
    for k, v in LABEL.items():
        if name.startswith(k):
            return v
    return 'measured (card)' if name.startswith(('send', 'receive', 'client card', 'server card')) else 'computed'


VARIANTS = [('loom', 'loom_stores'), ('rdma', 'rdma_write'), ('rdma', 'rdma_stage'), ('rdma', 'rdma_cqe'), ('rdma', 'rdma_read')]
hosts = sorted({re.sub(r'.*\.stamps_(\w+)\.tsv$', r'\1', f) for f in glob.glob(os.path.join(d, '*.stamps_*.tsv'))})
if len(hosts) != 2 or CLIENT not in hosts:
    sys.exit(f'want stamp dumps of two hosts incl. the client {CLIENT}, found {hosts}')
res = {}
print(f'# {d}: client {CLIENT}; per run the median over its rounds, here the median over runs [min-max], ns')
for system, var in VARIANTS:
    runs = {}
    for f in sorted(glob.glob(os.path.join(d, f'{var}_r*.client.log'))):
        m = re.match(rf'{var}_r(\d+)', os.path.basename(f))
        pre = f[:-len('.client.log')]
        logs = open(f).read() + (open(pre + '.server.log').read() if os.path.exists(pre + '.server.log') else '')
        if 'PASS' in logs:
            runs[int(m.group(1))] = pre       # a later attempt (_retry, _tryN) sorts after the first
    if not runs:
        continue
    per = {}
    print(f'== {system} {var}: {len(runs)} run(s)')
    for r in sorted(runs):
        q, note = one_run(runs[r], hosts)
        print(f'  r{r}: {note}')
        if q is None:
            continue
        for k, v in q.items():
            if v is not None:
                per.setdefault(k, []).append(v)
    for k, v in per.items():
        res[(system, var, k)] = (S.median(v), min(v), max(v), len(v))
        print(f'  {k:62} {S.median(v):8.0f}  [{min(v):.0f}-{max(v):.0f}] ({len(v)} runs, {label(k)})')
with open(os.path.join(d, 'stamps_breakdown.tsv'), 'w') as f:
    f.write('system\tvariant\tquantity\tmedian_ns\tmin_ns\tmax_ns\truns\tlabel\n')
    for (system, var, k), (m, lo, hi, n) in res.items():
        f.write(f'{system}\t{var}\t{k}\t{m:.0f}\t{lo:.0f}\t{hi:.0f}\t{n}\t{label(k)}\n')
rows = []
for system, var, pipe, bar in (('loom', 'loom_stores', 'Loom pipeline', 'loom'), ('rdma', 'rdma_write', 'perf_rdma vFPGA', 'rdma'),
                               ('rdma', 'rdma_stage', 'perf_rdma vFPGA', 'rdma_staged')):
    g = lambda k: res.get((system, var, k), (None,))[0]
    segs = [('PCIe + CPU (both ends)', 'PCIe and CPU', g('PCIe + CPU (residual, per round)'),
             'one-way - card stages - network, per round (computed)'),
            (f'{pipe} (send)', pipe, g('send: data in -> first beat to stack'), 'stamps 0 -> 2 (measured)'),
            ('network stack, wire, switch', 'network', g('network one way (A_rx - A_tx - (B_tx - B_rx)) / 2'),
             '((A_rx - A_tx) - (B_tx - B_rx)) / 2 from stamps (computed)'),
            (f'{pipe} (receive)', pipe, g('receive: rq_wr -> first landing beat'), 'stamps 4 -> 7 (measured)')]
    if any(s[2] is None for s in segs):
        print(f'stages: {bar} incomplete, no bar')
        continue
    t = 0.0
    for stage, cat, ns, src in segs:
        rows.append((bar, 'receiver', stage, cat, t, t + ns, src))
        t += ns
    print(f'bar {bar}: {" + ".join(f"{s[0]} {s[2]:.0f}" for s in segs)} = {t:.0f}'
          f' (one-way, host, paired rounds {g("one-way (host), rounds paired with stamps"):.0f})')
with open(os.path.join(d, 'stamps_stages.tsv'), 'w') as f:
    f.write('system\tbar\tstage\tcategory\tstart_ns\tend_ns\tsource\n')
    for r in rows:
        f.write('\t'.join([r[0], r[1], r[2], r[3], f'{r[4]:.0f}', f'{r[5]:.0f}', r[6]]) + '\n')
print('wrote', os.path.join(d, 'stamps_breakdown.tsv'), os.path.join(d, 'stamps_stages.tsv'))
