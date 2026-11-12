#!/usr/bin/env python3
"""ANALYTICAL MODEL (LoomNet, e8-astrasim/ANALYTICAL.md; 2026-10-20 owner: ns-3 dropped): copy of run_val.py with
BIN = e8-astrasim/bin/an_replay (same flow files, same configs, same single fitted constant, same measured data).
Validation of the simulator's model against the prototype (E2 latency, E1 throughput; then E4 and E5 as checks).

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
Measured data: ~/loom-experiments/e5_ptdma/20261019_2103_e124, 20261019_2141_e124, TABLE_20261020_1616_e5rerun.txt (was TABLE_20261019_1722_session.txt).
2026-10-25 night (owner: the model with the flag in the data, the protocol every prototype run now uses; the at-scale model
keeps its separate signal): every replayed message carries its flag in its last 8 B (one write of max(S, 8) B, no separate
8 B flag; the receiver sees the message when its last write lands); an acknowledgement without data (E1's ack, bc's ack)
stays an 8 B write. Measured data = the new image pair (loom-switch-stamp / perf_rdma-stamp-noila): E1/E2/E4
e5_ptdma/20261025_2032_fig9s (registered RDMA; E4 ordered only: flush has no flag-in-data form), E5 two ranks Loom
e5_ptdma/20261025_2152_lstep (stepfid_2) and RDMA e5_ptdma/20261025_1806_coll2f (hoststepf). Old version:
run_val_an.py.pre_fid_20261025 (separate flags, the 10-19/10-20 data).
2026-10-27 (owner: Fig 9 model lines, prototype parameters only, measurements, no fit): E5 = all five collectives (ag, a2a,
rs, ar_ring, bc) at 2 and 3 ranks (amy, rose, clara on one switch), against Fig 9's data, as ce_colln / rdma_colln
--acked-step --flag-in-data run them: per step every rank posts to its peers in rotated order (k + 1, k + 2, ...), waits
for its own sends once (Loom: the engine done; RDMA: the completions) and for every incoming block, then reduces (rs: N - 1
reductions of its chunk; ar_ring: one per reduce-scatter step). A step's time = its slowest rank; an iteration = the sum.
Three measured inputs (E1/E2/E4 unchanged):
  - PT_NS: the copy engine's CPU start + completion per copy (Loom's collectives push with PTDMA): 0.7 us, MEASURED (Fig 8 c:
    copy engine vs CPU load at 256 B without read-ahead, 8.16 vs 7.47 us, e2/20261026_1855_reads); a rank's further copies
    in a step add one submit each, MEASURED with ptq_bench (e5_ptdma/20261025_2125_bc3: user mode 0.29-0.30 us on amy/rose,
    ioctl 0.87-0.89 us on clara, which has no IOMMU; clara's first copy also pays the ioctl's difference)
  - TWO_WAY: the payload rate each direction gets when both directions of a card are busy (ag, a2a, rs, ar_ring), MEASURED
    with bidir_rdma (bidir/<run>_2way); one-way traffic (bc, E1, E2, E4) keeps the 100 Gbps link
  - REDUCE: the CPU's reduction per chunk (reduce_cpu as compiled in both tools, the received block cold), MEASURED with
    reduce_bench on amy (reduce_bench/<run>)
COLL_PT=0 / COLL_2W=0 switch the first two off (to show what each closes). Old version: run_val_an.py.pre_coll_20261027.
2026-10-27 PM (owner: "our prototype is the problem, not the model"; put it in the paper): at 3 ranks a card sends to one
peer and receives from another (two active QPs), and the prototype's RoCE stack then moves less than with one peer both
ways: PERM = the per-card rate of the probe "shift" (every rank sends 16 MiB to the next, ce_colln / rdma_colln
build_shift), MEASURED per system, the slower ring direction (e5_ptdma/20261027_1315_shift3: Loom 9.86 / 9.89, RDMA 9.13 /
9.35 GB/s; ag at 2 ranks in the same session 10.73 / 10.81). It replaces the two-way rate for ag/a2a/rs/ar_ring at 3 ranks
(COLL_PERM=0: off). The 3-rank all-gather is then no independent check (= 2 shifts, measured 1.00x for Loom).
Old version: run_val_an.py.pre_perm_20261027.
2026-10-27 PM (owner: "use the best numbers instead of what we measure on hardware and then say how much different we
are"): DEFAULT = the link's full rate everywhere (COLL_2W=0, COLL_PERM=0, as the at-scale model); the measured two-way and
3-rank rates only explain the gap (COLL_2W=1 COLL_PERM=1, the paper's % comments). The copy engine's cost and the
reductions stay (endpoint work, as RDMA's posts). Old version: run_val_an.py.pre_ideal_20261027.
Then (owner: idealize those too): DEFAULT = transfers only, the links at full rate, no copy-engine cost, no reductions
(COLL_PT=0, COLL_RED=0); everything measured (COLL_PT=1 COLL_2W=1 COLL_PERM=1 COLL_RED=1) explains the gap in the text.
Old version: run_val_an.py.pre_ideal2_20261027.
FINAL (owner, after seeing 33-54% gaps with the idealized model: "this percentage is too high", then "yes do it"): DEFAULT
= everything measured (COLL_PT=1 COLL_2W=1 COLL_PERM=1 COLL_RED=1): the model configured as the prototype, as the paper's
validation says; the idealized forms remain switchable (=0). Old version: run_val_an.py.pre_allmeas_20261027."""
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

H = os.path.expanduser('~/loom-experiments')
sys.path.insert(0, f'{H}/e5_ptdma')
import e124_table as T  # mci, first, samples (the paper's tables)
import table as TB      # first_runs, median_ci (E5 sessions)

BIN = '/scratch/harshanavkis/loom-proj/e8-astrasim/bin/an_replay'
BASE = '/scratch/harshanavkis/loom-proj/e8-astrasim/e8/cfg/steve_nic/base.txt'
D124 = DBULK = f'{H}/e5_ptdma/20261025_2032_fig9s'   # 2026-10-25 night: was 20261019_2103_e124 / 20261019_2141_e124
D124 = DBULK = os.environ.get('D124_DIR', D124)   # 2026-10-28 night: E1 / E2 / E4 session override (new images)
E5L, E5R = (f'{H}/e5_ptdma/20261025_2152_lstep', 'stepfid_2'), (f'{H}/e5_ptdma/20261025_1806_coll2f', 'hoststepf')   # was TABLE_20261020_2218_e5fin.txt
PCIE_GEN3X16 = 15.75 * 512 / (512 + 24)
LINE_GBS = 100 / 8 * 4096 / (4096 + 82)       # payload GB/s of the 100 Gbps link (computed, 12.25)
# 2026-10-27: the three measured inputs of the collectives (see the docstring)
PT_NS = int(os.environ.get('PT_NS', 700)) if os.environ.get('COLL_PT', '1') != '0' else 0   # 2026-10-28: PT_NS override (new images 820)
SUB_NS = {'user': 300, 'ioctl': 880}
RANK_SUB = {2: ('user', 'user'), 3: ('user', 'user', 'ioctl')}   # amy, rose, clara
BIDIR = f'{H}/bidir/20261027_1300_2way'
REDB = f'{H}/reduce_bench/20261027_amy'
SHIFT = f'{H}/e5_ptdma/20261027_1315_shift3'


def perm_gbs(sy):   # per-card rate each way at 3 ranks, the slower ring direction (MEASURED, median of 10 runs, slowest rank)
    S = 16 << 20
    return min(S / TB.median_ci(TB.first_runs([SHIFT], f'{sy}_{p}', 'shift', S))[0] / 1e3 for p in ('shift3', 'shift3r'))


def two_way_gbs():   # the slower direction's median over every timed run with both directions busy (MEASURED)
    import glob, statistics
    best = None
    for side in ('amy', 'rose'):
        v = [float(x) for p in glob.glob(f'{BIDIR}/both_run*.{side}.log')
             for x in re.findall(r'^ok +run [1-9]\d*: incoming .* = (\S+) GB/s', open(p).read(), re.M)]
        best = statistics.median(v) if best is None else min(best, statistics.median(v))
    return best


def reduce_ns():   # bytes -> median ns of one reduction (MEASURED)
    return {int(m[1]): float(m[2]) for m in re.finditer(r'^len +(\d+) B: median +(\S+) ns', open(f'{REDB}/reduce_bench.log').read(), re.M)}

COMMON = {
    'PACKET_PAYLOAD_SIZE': '4096', 'WIRE_BYTES_PER_PACKET': '82',
    'NIC_POSTER': 'host', 'NIC_SQ_MEM': 'host', 'NIC_BUF_MEM': 'host', 'NIC_CQ_MEM': 'host', 'NIC_RX_MEM': 'host',
    'PCIE_LINK_GBPS': f'{PCIE_GEN3X16:.2f}', 'PCIE_MRRS': '512',
}
SYS = {
    'loom': {'NIC_PUSH': '1', 'NIC_BF': '1', 'INLINE_MAX': '1000000000', 'WQE_BYTES': '0', 'NIC_TX_NS': '84', 'NIC_RX_NS': '28'},
    'rdma': {'NIC_PUSH': '0', 'NIC_BF': '1', 'INLINE_MAX': '0', 'NIC_TX_NS': '0', 'NIC_RX_NS': '0'},
}


def config(out, name, delay_ns, n=2, gbps=100.0, host_gbps=None):   # n hosts on one switch (node n); host_gbps {h: Gbps} per host
    topo = f'{out}/topo_{name}.txt'
    hg = host_gbps or {}
    open(topo, 'w').write(f'{n + 1} 1 {n}\n{n}\n' + ''.join(f'{h} {n} {hg.get(h, gbps):.4f}Gbps {delay_ns / 1e6:.6f}ms 0\n' for h in range(n)))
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
    return [fl(0, 0, 1, 1, max(s, 8), 0)]     # both: one message with its flag in its last 8 B (0 = the 8 B flag alone)


def e2_model(sysname, r):
    return r[0]['last'] / 1e3


def e1_n(s):
    return min((64 << 20) // s, 1024)


def e1_flows(sysname, s):
    n = e1_n(s)
    return [fl(0, 0, 1, n, s, 0), fl(1, 1, 0, 0, 0, 1, when='after 0')]   # the last copy carries the flag; then the 8 B ack


def e1_model(sysname, s, r):
    end = r[1]['sig'] if sysname == 'loom' else max(r[1]['sig'], r[0]['cqe'])
    return e1_n(s) * s / end           # B/ns = GB/s


E4PTS = (('dispatch', 1), ('dispatch', 16), ('dispatch', 128), ('combine', 1), ('combine', 16), ('combine', 128))


def e4_shape(op, t):
    p = T.first(D124, f'e4_loom_{op}_t{t}', 'DISPATCH PASS')
    m = re.search(r'(\d+) messages of (\d+) B', open(p + '.client.log').read())
    return int(m[1]), int(m[2])


def e4_flows(variant, n, b):   # the last message carries the flag
    if variant == 'loom':
        return [fl(0, 0, 1, n, b, 0)]
    return [fl(0, 0, 1, n, b, 0, sq=32)]


E5SIZES = (1 << 10, 4 << 10, 16 << 10, 64 << 10, 256 << 10, 1 << 20, 4 << 20, 16 << 20)
COLLS = ('ag', 'a2a', 'rs', 'ar_ring', 'bc')


def chunk(N, S, j):   # rank j's chunk, as the tools (C rounded up to 128 B)
    C = (S + N * 128 - 1) // (N * 128) * 128
    return min(S, (j + 1) * C) - min(S, j * C)


def coll_steps(coll, N, S):
    """one iteration's steps (not bc): [(sends, reduces)], sends = [(src, dst, bytes)] in each rank's posting order,
    reduces = {rank: [bytes, ...]} after the step's waits"""
    peers = lambda k: [(k + i) % N for i in range(1, N)]
    if coll == 'ag':
        return [([(k, q, S) for k in range(N) for q in peers(k)], {})]
    if coll in ('a2a', 'rs'):
        return [([(k, q, chunk(N, S, q)) for k in range(N) for q in peers(k)],
                 {k: [chunk(N, S, k)] * (N - 1) for k in range(N)} if coll == 'rs' else {})]
    return ([([(k, (k + 1) % N, chunk(N, S, (k - t) % N)) for k in range(N)], {k: [chunk(N, S, (k - t - 1) % N)] for k in range(N)})
             for t in range(N - 1)] +
            [([(k, (k + 1) % N, chunk(N, S, (k + 1 - t) % N)) for k in range(N)], {}) for t in range(N - 1)])


def start_ns(sysname, N, k, j):   # when rank k's j-th copy of a step leaves the CPU: Loom's engine start + submits
    if sysname != 'loom' or not PT_NS:
        return 0
    return PT_NS - SUB_NS['user'] + (j + 1) * SUB_NS[RANK_SUB[N][k]]


def coll_model(sysname, coll, N, S, cfg, out, red):
    """us per collective; cfg = the config for this rank count (two-way rate for ag/a2a/rs/ar_ring, the link's for bc)"""
    own = 'out' if sysname == 'loom' else 'cqe'   # acked: Loom's engine done, RDMA's completions
    tag = f'c{N}_{sysname}_{coll}_{S}'
    if coll == 'bc':
        # the root's copies (the flag in their last 8 B), then each receiver's 8 B ack (Loom: a CPU store, RDMA: a WRITE);
        # the period is the root's loop (all acks and its own completions), as the 2-rank model before
        P = [(0, q) for q in range(1, N)]
        fls = [fl(f, 0, q, 1, S, 0, when=f'start {start_ns(sysname, N, 0, f)}') for f, (_, q) in enumerate(P)]
        fls += [fl(len(P) + f, q, 0, 0, 0, 1, when=f'after {f}') for f, (_, q) in enumerate(P)]
        r = run(cfg, fls, out, tag)
        return max(max(r[len(P) + f]['sig'] for f in range(len(P))), max(r[f][own] for f in range(len(P)))) / 1e3
    total = 0.0
    for i, (sends, reds) in enumerate(coll_steps(coll, N, S)):
        nth, fls = {}, []
        for f, (k, q, b) in enumerate(sends):
            j = nth[k] = nth.get(k, -1) + 1
            fls.append(fl(f, k, q, 1, b, 0, when=f'start {start_ns(sysname, N, k, j)}'))
        r = run(cfg, fls, out, f'{tag}_s{i}')
        total += max(max(max(r[f]['last'] for f, s in enumerate(sends) if s[1] == k),
                         max(r[f][own] for f, s in enumerate(sends) if s[0] == k)) + sum(red.get(b, 0) for b in reds.get(k, []))
                     for k in range(N))
    return total / 1e3


# ---------------------------------------------------------------- measured
def meas_e2():
    m = {}
    for s in (0, 64, 256, 1024, 4096, 16384, 65536):
        for key, d, pat, w in (('stores', D124, 'e2_stores_{s}', 'PINGPONG PASS'), ('ptdma', D124, 'e2_ptdma_{s}', 'PINGPONG PASS'),
                               ('rdma', DBULK, 'e2_rdma_bulk_reg_{s}', 'RDMA PINGPONG PASS'), ('rdma64', D124, 'e2_rdma_chunk64_reg_{s}', 'RDMA PINGPONG PASS')):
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
            q = f'{D124}/e1_rdma_reg_{s}{suf}'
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
    R = {(k, mo): fields(T.first(D124, f'e4_rdma_reg_{k[0]}_t{k[1]}_{mo}', 'RDMA DISPATCH PASS') + '.client.log')
         for k in E4PTS + (('dispatch', 0),) for mo in ('ordered',)}
    lf, rf = L[('dispatch', 0)]['ack back'] / 2, R[(('dispatch', 0), 'ordered')]['ack back'] / 2
    m = {}
    for k in E4PTS:
        m[('loom', k)] = dict(free=L[k]['engine done'], deliv=L[k]['ack back'] - lf)
        o = R[(k, 'ordered')]
        m[('ordered', k)] = dict(issued=o['signal issued'], free=o['completions'], deliv=o['ack back'] - rf)
    return m, lf, rf


# Fig 9's data (as e5_ptdma/plot_coll_stage.py): Loom 20261025_2152_lstep, RDMA registered 20261025_1806_coll2f / _1451_coll3
E5 = f'{H}/e5_ptdma'
E5SESS = {2: [f'{E5}/20261025_2152_lstep', f'{E5}/20261025_1806_coll2f'], 3: [f'{E5}/20261025_2152_lstep', f'{E5}/20261025_1451_coll3']}
if os.environ.get('E5PRE'):   # 2026-10-28 (night, window-32 images): newer sessions first (first match wins), "2:dir,3:dir"
    for kv in os.environ['E5PRE'].split(','):
        k, d = kv.split(':', 1)
        E5SESS[int(k)].insert(0, d)
E5V = {'loom': lambda n, c: f'stepfidst_{n}' if c == 'bc' else f'stepfid_{n}', 'rdma': lambda n, c: 'hoststepf'}


def meas_e5():   # per run the slowest rank, median of the 10 timed runs (table.py)
    return {(sy, n, c, s): TB.median_ci(TB.first_runs(E5SESS[n], E5V[sy](n, c), c, s))[0]
            for n in (2, 3) for c in COLLS for s in E5SIZES for sy in ('loom', 'rdma')}


def err(model, meas):
    return (model - meas) / meas * 100


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else f'{H}/val_model/runs_an/{time.strftime("%Y%m%d_%H%M")}'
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
    # collectives: the two-way rate where both directions carry data, the link's otherwise (bc); 2 or 3 hosts
    tw = two_way_gbs() if os.environ.get('COLL_2W', '1') != '0' else LINE_GBS
    perm = ({sy: perm_gbs(sy) for sy in ('loom', 'rdma')} if os.environ.get('COLL_PERM', '1') != '0' else {'loom': tw, 'rdma': tw})
    rate = lambda sy, n, c: LINE_GBS if c == 'bc' else tw if n == 2 else perm[sy]
    ccfg = {(sy, n, c): config(out, f'{sy}_n{n}_{"bc" if c == "bc" else "tw"}', d, n, 100 * rate(sy, n, c) / LINE_GBS)
            for sy in ('loom', 'rdma') for n in (2, 3) for c in ('bc', 'ag')}
    red = reduce_ns() if os.environ.get('COLL_RED', '1') != '0' else {}
    rep = [f'# ANALYTICAL model (an_replay) vs prototype, {time.strftime("%Y-%m-%d %H:%M")}; configs {out}/{{loom,rdma}}.txt',
           f'# fitted: link delay {d:.0f} ns per link (2 links), so that {fit} 8 B one-way = {want:.2f} us measured '
           f'(model with 0 delay {s0:.2f} us -> {s1:.2f} us); PCIe {PCIE_GEN3X16:.2f} GB/s (computed, Gen3 x16 MPS 512)',
           f'# collectives (MEASURED inputs): copy engine {PT_NS} ns per copy + submits {SUB_NS} ns; two-way rate {tw:.2f} GB/s '
           f'({BIDIR}; the link {LINE_GBS:.2f}); 3 ranks {perm["loom"]:.2f} / {perm["rdma"]:.2f} (Loom / RDMA, {SHIFT}); reductions {REDB}']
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
            for v in ('loom', 'ordered'):
                jobs[('e4', v, (op, t))] = ex.submit(run, cfg['loom' if v == 'loom' else 'rdma'], e4_flows(v, n, b), out, f'e4_{v}_{op}_{t}')
        for n in (2, 3):
            for coll in COLLS:
                for s in E5SIZES:
                    for sy in ('loom', 'rdma'):
                        jobs[('e5', sy, n, coll, s)] = ex.submit(coll_model, sy, coll, n, s, ccfg[(sy, n, 'bc' if coll == 'bc' else 'ag')], out, red)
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
        rl, ro = res[('e4', 'loom', k)][0], res[('e4', 'ordered', k)][0]
        L, O = m4[('loom', k)], m4[('ordered', k)]
        mod = dict(loom=dict(free=rl['out'] / 1e3, deliv=rl['last'] / 1e3),
                   ordered=dict(issued=ro['posted'] / 1e3, free=ro['cqe'] / 1e3, deliv=ro['last'] / 1e3))
        rep.append(f'{op} {t:>3}: Loom src free {L["free"]:7.1f}/{mod["loom"]["free"]:7.1f} ({err(mod["loom"]["free"], L["free"]):+4.0f}%) '
                   f'deliv {L["deliv"]:7.1f}/{mod["loom"]["deliv"]:7.1f} ({err(mod["loom"]["deliv"], L["deliv"]):+4.0f}%) | '
                   f'ord issued {O["issued"]:6.1f}/{mod["ordered"]["issued"]:6.1f} compl {O["free"]:6.1f}/{mod["ordered"]["free"]:6.1f} '
                   f'deliv {O["deliv"]:6.1f}/{mod["ordered"]["deliv"]:6.1f} ({err(mod["ordered"]["deliv"], O["deliv"]):+4.0f}%)')
        for v, M in (('loom', L), ('ordered', O)):
            for met, me in M.items():
                row('e4', v, f'{op}_{t}', met, me, mod[v][met])
    m5 = meas_e5()
    rep.append('\nE5 us per collective, acked per step (measured median of 10 runs, slowest rank; model)')
    for n in (2, 3):
        for coll in COLLS:
            for s in E5SIZES:
                ml, mr = res[('e5', 'loom', n, coll, s)], res[('e5', 'rdma', n, coll, s)]
                a, b = m5[('loom', n, coll, s)], m5[('rdma', n, coll, s)]
                rep.append(f'{n} {coll:>7} {s:>9}  Loom {a:8.2f} model {ml:8.2f} ({err(ml, a):+5.1f}%)   RDMA {b:8.2f} model {mr:8.2f} '
                           f'({err(mr, b):+5.1f}%)   ratio meas {b / a:.2f} model {mr / ml:.2f} ({err(mr / ml, b / a):+5.1f}%)')
                exn = "e5" if n == 2 else f"e5n{n}"   # "e5" = two ranks, as before
                row(exn, "loom", f"{coll}_{s}", "us", a, ml); row(exn, "rdma", f'{coll}_{s}', 'us', b, mr)
    open(f'{out}/compare.tsv', 'w').write('\n'.join(tsv) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


if __name__ == '__main__':
    # 2026-10-27 (owner: every experiment on the ASTRA-sim layer): this driver uses a hand-written replayer; the
    # default is run_val_astra.py. Its helpers stay importable (the ASTRA-sim drivers reuse its configs).
    if os.environ.get('ALLOW_REPLAYER') != '1':
        sys.exit('run_val_an.py is retired (hand-written replayer): use run_val_astra.py, or ALLOW_REPLAYER=1 to rerun it')
    main()
