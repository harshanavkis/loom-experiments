#!/usr/bin/env python3
"""Validation of the simulator's model against the prototype (E2 latency, E1 throughput; then E4 and E5 as checks).

  python3 -I run_val.py [out dir]        (default: runs/<date_time>)

The model is the sim's NIC model (HOST_IF_MODE nic, astra-sim-fresh ns-3, the e8 configs) with the model's own host
interaction (steve_nic/base.txt: PCIe latencies, read/write paths, completions), set to the prototype's links and
memories, all physical or configuration facts, nothing fitted to a measurement:
  - 100 Gbps links, RoCE MTU 4096 (Coyote), 82 B per packet on the wire, one switch
  - every buffer in host memory (sources, send queue, completions, landings), the poster is the host
  - the switch card's PCIe link: Gen3 x16 (8 GT/s x16, logged 2026-10-14), MPS / MRRS 512:
    15.75 GB/s x 512 / (512 + 24) = 15.05 GB/s payload (computed); PCIE_MRRS 512
  - Loom: NIC_PUSH (the source's posted writes carry the data, no completions), Loom's 21 / 7 cycles at 250 MHz (RTL)
  - RDMA: the request goes with the doorbell (NIC_BF 1: Coyote takes the whole command in one MMIO store), the NIC reads
    the payload from host memory, a completion per write
ONE fitted constant: the link delay (both links), which carries what both systems share and the model does not
describe (the U280's network stack and MACs, the switch, the cables); fitted so that the model's 8 B one-way time
through Loom equals E2's measured 8 B CPU-store one-way time. Everything else is a prediction.
Benchmark semantics (from the tools' sources): E2 one-way = round trip / 2 (Loom: message, then an 8 B flag; RDMA one
write: the message with the flag in its last 8 B); E1 = N copies of the same message, then the receiver's 8 B ack, the
rate up to the ack (RDMA: and every completion); E4 dispatch/combine, send queue 32 for RDMA; E5 two ranks, both
acked (Loom: the source may be reused; RDMA: completions), ag / a2a / bc (rs / ar need the CPU's reduction, not modelled).
Measured data: ~/loom-experiments/e5_ptdma/20261019_2103_e124, 20261019_2141_e124, TABLE_20261020_1616_e5rerun.txt (was TABLE_20261019_1722_session.txt)."""
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

H = os.path.expanduser('~/loom-experiments')
sys.path.insert(0, f'{H}/e5_ptdma')
import e124_table as T  # mci, first, samples (the paper's tables)

BIN = f'{H}/val_model/bin/proto-replay'

# refuse a binary not built from the current model sources (2026-10-20 stale-binary pilot)
for _b in (BIN,):
    _r = subprocess.run(['/scratch/harshanavkis/loom-proj/e8-astrasim/tools/check_ns3_build.sh', _b], capture_output=True, text=True)
    print(_r.stdout.strip())
    if _r.returncode:
        sys.exit(_r.stdout + _r.stderr)
BASE = '/scratch/harshanavkis/loom-proj/e8-astrasim/e8/cfg/steve_nic/base.txt'
D124, DBULK = f'{H}/e5_ptdma/20261019_2103_e124', f'{H}/e5_ptdma/20261019_2141_e124'
E5TAB = f'{H}/e5_ptdma/TABLE_20261020_1616_e5rerun.txt'   # 2026-10-20: E5 rerun (owner: Fig 10 from this session)
PCIE_GEN3X16 = 15.75 * 512 / (512 + 24)

COMMON = {
    'PACKET_PAYLOAD_SIZE': '4096', 'WIRE_BYTES_PER_PACKET': '82',
    'NIC_POSTER': 'host', 'NIC_SQ_MEM': 'host', 'NIC_BUF_MEM': 'host', 'NIC_CQ_MEM': 'host', 'NIC_RX_MEM': 'host',
    'PCIE_LINK_GBPS': f'{PCIE_GEN3X16:.2f}', 'PCIE_MRRS': '512',
}
SYS = {
    'loom': {'NIC_PUSH': '1', 'NIC_BF': '1', 'INLINE_MAX': '1000000000', 'WQE_BYTES': '0', 'NIC_TX_NS': '84', 'NIC_RX_NS': '28'},
    'rdma': {'NIC_PUSH': '0', 'NIC_BF': '1', 'INLINE_MAX': '0', 'NIC_TX_NS': '0', 'NIC_RX_NS': '0'},
}


def config(out, name, delay_ns):
    topo = f'{out}/topo_{name}.txt'
    open(topo, 'w').write(f'3 1 2\n2\n0 2 100Gbps {delay_ns / 1e6:.6f}ms 0\n1 2 100Gbps {delay_ns / 1e6:.6f}ms 0\n')
    kv = dict(COMMON, **SYS[name.split('_')[0]], TOPOLOGY_FILE=topo)
    lines = []
    for l in open(BASE):
        k = l.split()[0] if l.split() else ''
        if k == 'NODE_HOST' or k in kv:
            continue
        lines.append(l.rstrip('\n'))
    lines += [f'{k} {v}' for k, v in kv.items()]
    p = f'{out}/{name}.txt'
    open(p, 'w').write('\n'.join(lines) + '\n')
    return p


def run(cfg, flows, out, name):
    rf, of = f'{out}/runs/{name}.flow', f'{out}/runs/{name}.out'
    open(rf, 'w').write('\n'.join(flows) + '\n')
    r = subprocess.run([BIN, cfg, rf, of], capture_output=True, text=True)
    open(f'{out}/runs/{name}.log', 'w').write(r.stdout + r.stderr)
    if r.returncode:
        raise RuntimeError(f'{name}: exit {r.returncode}')
    res = {}
    for l in open(of):
        v = l.split()
        res[int(v[1])] = dict(start=int(v[2]), posted=int(v[3]), last=int(v[4]), sig=int(v[5]), cqe=int(v[6]), out=int(v[7]))
    return res


def fl(i, src, dst, n, b, sig=1, flush=0, sq=0, when='start 0'):
    return f'flow {i} {src} {dst} 0 {n} {b} {sig} {flush} {sq} {when}'


# ---------------------------------------------------------------- the points
def e2_flows(sysname, s):
    if sysname == 'loom':
        return [fl(0, 0, 1, 1 if s else 0, s, 1)]
    return [fl(0, 0, 1, 1, s + 8, 0)]          # RDMA one write: the message with its flag in the last 8 B


def e2_model(sysname, r):
    return (r[0]['sig'] if sysname == 'loom' else r[0]['last']) / 1e3


def e1_n(s):
    return min((64 << 20) // s, 1024)


def e1_flows(sysname, s):
    n = e1_n(s)
    if sysname == 'loom':
        return [fl(0, 0, 1, n, s, 1), fl(1, 1, 0, 0, 0, 1, when='after 0')]
    return [fl(0, 0, 1, n, s, 0), fl(1, 1, 0, 0, 0, 1, when='after 0')]


def e1_model(sysname, s, r):
    end = r[1]['sig'] if sysname == 'loom' else max(r[1]['sig'], r[0]['cqe'])
    return e1_n(s) * s / end           # B/ns = GB/s


E4PTS = (('dispatch', 1), ('dispatch', 16), ('dispatch', 128), ('combine', 1), ('combine', 16), ('combine', 128))


def e4_shape(op, t):
    p = T.first(D124, f'e4_loom_{op}_t{t}', 'DISPATCH PASS')
    m = re.search(r'(\d+) messages of (\d+) B', open(p + '.client.log').read())
    return int(m[1]), int(m[2])


def e4_flows(variant, n, b):
    if variant == 'loom':
        return [fl(0, 0, 1, n, b, 1)]
    return [fl(0, 0, 1, n, b, 1, flush=1 if variant == 'flush' else 0, sq=32)]


E5SIZES = (1 << 10, 4 << 10, 16 << 10, 64 << 10, 256 << 10, 1 << 20, 4 << 20, 16 << 20)


def e5_flows(sysname, coll, s):
    b = s // 2 if coll == 'a2a' else s
    if coll in ('ag', 'a2a'):
        return [fl(0, 0, 1, 1, b, 1), fl(1, 1, 0, 1, b, 1)]
    return [fl(0, 0, 1, 1, s, 1), fl(1, 1, 0, 0, 0, 1, when='after 0')]   # bc: data + flag, then the receiver's ack


def e5_model(sysname, coll, r):
    own = (lambda f: r[f]['out']) if sysname == 'loom' else (lambda f: r[f]['cqe'])   # acked: the source may be reused
    if coll in ('ag', 'a2a'):
        return max(max(r[1]['sig'], own(0)), max(r[0]['sig'], own(1))) / 1e3
    # bc: the period is rank 0's loop (data + flag, then the ack and its own completions); rank 1's wait for its ack's
    # completion overlaps the next iteration's data, so it does not add (back-to-back iterations, as measured)
    return max(r[1]['sig'], own(0)) / 1e3


# ---------------------------------------------------------------- measured
def meas_e2():
    m = {}
    for s in (0, 64, 256, 1024, 4096, 16384, 65536):
        for key, d, pat, w in (('stores', D124, 'e2_stores_{s}', 'PINGPONG PASS'), ('ptdma', D124, 'e2_ptdma_{s}', 'PINGPONG PASS'),
                               ('rdma', DBULK, 'e2_rdma_bulk_{s}', 'RDMA PINGPONG PASS'), ('rdma64', D124, 'e2_rdma_{s}', 'RDMA PINGPONG PASS')):
            p = T.first(d, pat.format(s=s), w)
            v = T.samples(p + '.oneway_ns.txt') if p else []
            m[(key, s)] = T.mci([x / 1e3 for x in v]) if len(v) >= 100 else None
    return m


def meas_e1():
    m = {}
    for s in (4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864):
        pl = T.first(D124, f'e1_loom_{s}', 'G4 PASS')
        la = [float(x) for x in re.findall(r'ack back \S+ us after the first start \((\S+) GB/s', open(pl + '.client.log').read())][1:]
        pr = None
        for suf in ('', '_try2', '_try3'):
            q = f'{D124}/e1_rdma_{s}{suf}'
            if os.path.exists(q + '.server.log') and 'LAND SERVER PASS' in open(q + '.server.log').read():
                pr = q
                break
        ra = [float(x[1]) for x in re.findall(r'^ok +run (\d+): .* = (\S+) GB/s', open(pr + '.client.log').read(), re.M) if x[0] != '0']
        m[('loom', s)], m[('rdma', s)] = T.mci(la), T.mci(ra)
    return m


def meas_e4():
    rx = re.compile(r'^(dispatch|combine) (\d+) tokens.*?\): (.*)$', re.M)

    def fields(p):
        mm = rx.search(open(p).read())
        return {k: float(v) for k, v in re.findall(r'(copies|signal issued|completions|ack back|engine done) ([0-9.]+) \[', mm[3])}
    L = {k: fields(T.first(D124, f'e4_loom_{k[0]}_t{k[1]}', 'DISPATCH PASS') + '.client.log') for k in E4PTS + (('dispatch', 0),)}
    R = {(k, mo): fields(T.first(D124, f'e4_rdma_{k[0]}_t{k[1]}_{mo}', 'RDMA DISPATCH PASS') + '.client.log')
         for k in E4PTS + (('dispatch', 0),) for mo in ('ordered', 'flush')}
    lf, rf = L[('dispatch', 0)]['ack back'] / 2, R[(('dispatch', 0), 'ordered')]['ack back'] / 2
    m = {}
    for k in E4PTS:
        m[('loom', k)] = dict(free=L[k]['engine done'], deliv=L[k]['ack back'] - lf)
        o, f = R[(k, 'ordered')], R[(k, 'flush')]
        m[('ordered', k)] = dict(issued=o['signal issued'], free=o['completions'], deliv=o['ack back'] - rf)
        m[('flush', k)] = dict(issued=f['signal issued'], free=f['signal issued'], deliv=f['ack back'] - rf)
    return m, lf, rf


def meas_e5():
    txt = open(E5TAB).read()
    m = {}
    for coll in ('ag', 'a2a', 'bc'):
        mb = re.search(rf'^{coll}\n(.*?)(?:\n\n|\Z)', txt, re.M | re.S)
        if not mb:
            continue   # 2026-10-20 rerun has no bc (dropped from Fig 10 and the text)
        blk = mb[1].splitlines()
        hdr = re.split(r'\s{2,}', blk[0].strip())
        for l in blk[1:]:
            size = l.split()[0]
            vals = re.findall(r'(\S+) \[\S+ \S+\]|( - )', l)
            cells = [v[0] if v[0] else None for v in vals]
            col = {h: c for h, c in zip(hdr[1:], cells)}
            s = int(size[:-1]) << (10 if size.endswith('K') else 20)
            m[('loom', coll, s)] = float(col['bc (a) ack' if coll == 'bc' else 'Loom PTDMA ack'])   # bc: the paper's (ack = CPU store)
            m[('rdma', coll, s)] = float(col['RDMA host ack'])
    return m


def err(model, meas):
    return (model - meas) / meas * 100


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else f'{H}/val_model/runs/{time.strftime("%Y%m%d_%H%M")}'
    os.makedirs(f'{out}/runs', exist_ok=True)
    m2 = meas_e2()
    # ---- the one fitted constant: link delay so that the model's Loom 8 B one-way = E2's 8 B CPU store
    fit = os.environ.get('FIT', 'loom')           # FIT=rdma: fit to RDMA's 8 B one-way instead (sensitivity check)
    want = m2[('stores' if fit == 'loom' else 'rdma', 0)][0]
    c0 = config(out, f'{fit}_fit0', 0)
    s0 = e2_model(fit, run(c0, e2_flows(fit, 0), out, 'fit0'))
    d = (want - s0) * 1e3 / 2                     # ns per link (two links in the path)
    cfg = {k: config(out, k, d) for k in ('loom', 'rdma')}
    s1 = e2_model(fit, run(cfg[fit], e2_flows(fit, 0), out, 'fit1'))
    rep = [f'# model vs prototype, {time.strftime("%Y-%m-%d %H:%M")}; configs {out}/{{loom,rdma}}.txt',
           f'# fitted: link delay {d:.0f} ns per link (2 links), so that {fit} 8 B one-way = {want:.2f} us measured '
           f'(model with 0 delay {s0:.2f} us -> {s1:.2f} us); PCIe {PCIE_GEN3X16:.2f} GB/s (computed, Gen3 x16 MPS 512)']
    jobs = {}
    with ThreadPoolExecutor(16) as ex:
        for s in (0, 64, 256, 1024, 4096, 16384, 65536):
            for sy in ('loom', 'rdma'):
                jobs[('e2', sy, s)] = ex.submit(run, cfg[sy], e2_flows(sy, s), out, f'e2_{sy}_{s}')
        for s in (4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864):
            for sy in ('loom', 'rdma'):
                jobs[('e1', sy, s)] = ex.submit(run, cfg[sy], e1_flows(sy, s), out, f'e1_{sy}_{s}')
        for op, t in E4PTS:
            n, b = e4_shape(op, t)
            for v in ('loom', 'ordered', 'flush'):
                jobs[('e4', v, (op, t))] = ex.submit(run, cfg['loom' if v == 'loom' else 'rdma'], e4_flows(v, n, b), out, f'e4_{v}_{op}_{t}')
        for coll in ('ag', 'a2a'):   # 2026-10-20: bc dropped (not in Fig 10 / the text)
            for s in E5SIZES:
                for sy in ('loom', 'rdma'):
                    jobs[('e5', sy, coll, s)] = ex.submit(run, cfg[sy], e5_flows(sy, coll, s), out, f'e5_{sy}_{coll}_{s}')
        res = {k: j.result() for k, j in jobs.items()}
    tsv = ['exp\tsystem\tpoint\tmetric\tmeasured\tmodel\terr_pct']

    def row(exp, sy, pt, met, me, mo):
        tsv.append(f'{exp}\t{sy}\t{pt}\t{met}\t{me:.3f}\t{mo:.3f}\t{err(mo, me):+.1f}')
    rep.append('\nE2 one-way, us (measured median of 4,000; model)')
    rep.append(f'{"size":>6} {"stores":>8} {"PTDMA":>8} {"Loom model":>10} {"err st/pt":>12} | {"RDMA 1 wr":>9} {"model":>8} {"err":>7} | {"RDMA 64B":>8}')
    for s in (0, 64, 256, 1024, 4096, 16384, 65536):
        ml, mr = e2_model('loom', res[('e2', 'loom', s)]), e2_model('rdma', res[('e2', 'rdma', s)])
        st, pt, rd, r64 = (m2[(k, s)][0] for k in ('stores', 'ptdma', 'rdma', 'rdma64'))
        rep.append(f'{s:>6} {st:8.2f} {pt:8.2f} {ml:10.2f} {err(ml, st):+5.0f}/{err(ml, pt):+4.0f}% | {rd:9.2f} {mr:8.2f} {err(mr, rd):+6.1f}% | {r64:8.2f}')
        row('e2', 'loom_stores', s, 'oneway_us', st, ml); row('e2', 'loom_ptdma', s, 'oneway_us', pt, ml); row('e2', 'rdma', s, 'oneway_us', rd, mr)
    m1 = meas_e1()
    rep.append('\nE1 GB/s up to the receiver\'s ack (measured median of 10 runs; model)')
    for s in (4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864):
        ml, mr = e1_model('loom', s, res[('e1', 'loom', s)]), e1_model('rdma', s, res[('e1', 'rdma', s)])
        a, b = m1[('loom', s)][0], m1[('rdma', s)][0]
        rep.append(f'{s:>9}  Loom {a:6.2f} model {ml:6.2f} ({err(ml, a):+5.1f}%)   RDMA {b:6.2f} model {mr:6.2f} ({err(mr, b):+5.1f}%)')
        row('e1', 'loom', s, 'gbps', a, ml); row('e1', 'rdma', s, 'gbps', b, mr)
    m4, lf, rf = meas_e4()
    rep.append(f'\nE4 us (measured median of 21 runs; model); measured delivered = ack back - flag one-way ({lf:.2f} / {rf:.2f})')
    for op, t in E4PTS:
        k = (op, t)
        rl, ro, rfl = res[('e4', 'loom', k)][0], res[('e4', 'ordered', k)][0], res[('e4', 'flush', k)][0]
        L, O, F = m4[('loom', k)], m4[('ordered', k)], m4[('flush', k)]
        mod = dict(loom=dict(free=rl['out'] / 1e3, deliv=rl['sig'] / 1e3),
                   ordered=dict(issued=ro['posted'] / 1e3, free=ro['cqe'] / 1e3, deliv=ro['sig'] / 1e3),
                   flush=dict(issued=rfl['posted'] / 1e3, free=rfl['posted'] / 1e3, deliv=rfl['sig'] / 1e3))
        rep.append(f'{op} {t:>3}: Loom src free {L["free"]:7.1f}/{mod["loom"]["free"]:7.1f} ({err(mod["loom"]["free"], L["free"]):+4.0f}%) '
                   f'deliv {L["deliv"]:7.1f}/{mod["loom"]["deliv"]:7.1f} ({err(mod["loom"]["deliv"], L["deliv"]):+4.0f}%) | '
                   f'ord issued {O["issued"]:6.1f}/{mod["ordered"]["issued"]:6.1f} compl {O["free"]:6.1f}/{mod["ordered"]["free"]:6.1f} '
                   f'deliv {O["deliv"]:6.1f}/{mod["ordered"]["deliv"]:6.1f} ({err(mod["ordered"]["deliv"], O["deliv"]):+4.0f}%) | '
                   f'flush issued {F["issued"]:6.1f}/{mod["flush"]["issued"]:6.1f} deliv {F["deliv"]:6.1f}/{mod["flush"]["deliv"]:6.1f} '
                   f'({err(mod["flush"]["deliv"], F["deliv"]):+4.0f}%)')
        for v, M in (('loom', L), ('ordered', O), ('flush', F)):
            for met, me in M.items():
                row('e4', v, f'{op}_{t}', met, me, mod[v][met])
    m5 = meas_e5()
    rep.append('\nE5 us per collective, both acked (measured median of 10 runs, slower rank; model)')
    for coll in ('ag', 'a2a'):
        for s in E5SIZES:
            ml, mr = e5_model('loom', coll, res[('e5', 'loom', coll, s)]), e5_model('rdma', coll, res[('e5', 'rdma', coll, s)])
            a, b = m5[('loom', coll, s)], m5[('rdma', coll, s)]
            rep.append(f'{coll:>3} {s:>9}  Loom {a:8.2f} model {ml:8.2f} ({err(ml, a):+5.1f}%)   RDMA {b:8.2f} model {mr:8.2f} ({err(mr, b):+5.1f}%)'
                       f'   ratio meas {b / a:.2f} model {mr / ml:.2f}')
            row('e5', 'loom', f'{coll}_{s}', 'us', a, ml); row('e5', 'rdma', f'{coll}_{s}', 'us', b, mr)
    open(f'{out}/compare.tsv', 'w').write('\n'.join(tsv) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


if __name__ == '__main__':
    main()
