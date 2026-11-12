#!/usr/bin/env python3
"""2026-10-27 (owner: "everything should be going through astra sim"; "we already have a network stack that works how we
want in astrasim, just use that"; "even figure 8 should just be using astrasim, for the modelled stuff"): every model
number of the prototype sections through ASTRA-sim itself, the at-scale pipeline unchanged (replaces run_val_an.py's
an_replay flows): Chakra ETs (e8-astrasim/tools/gen_p2p.py, gen_coll.py, gen_bcast.py) -> AstraSim_Analytical_Loom (the
LoomNet frontend, as run_an.sh; ASTRA_CONCURRENT_SENDS=1 as the at-scale MoE runs: a GPU's sends in flight together)
with the prototype's network configs (run_val_an.config: steve_nic/base.txt + 100 Gbps links, RoCE MTU 4096, 82 B per
packet, one switch, Gen3 x16 15.04 GB/s, host memory everywhere, Loom NIC_PUSH + its 21 / 7 cycles at 250 MHz, RDMA
NIC_BF). Messages as the at-scale model sends them (data, then an 8 B signal).
  fit   the link delay (the one fitted constant, as before): Loom 8 B one-way = E2's measured 4.05 us
  E2    one message rank 0 -> 1 (8 B .. 64 KiB): one-way = rank 1's finish                                  (Fig 8 a)
  E1    N = min(64 MiB / S, 1024) messages at once, then rank 1's 8 B ack: GB/s = N S / rank 0's finish (its sends
        released: Loom out, RDMA every completion, and the ack seen)                                         (Fig 8 b)
  E4    the dispatch / combine shapes (n messages of b B, from the runs' logs) at once: delivered = rank 1's finish,
        buffers free = rank 0's finish                                                                      (text)
  E5    ag, a2a, rs, ar_ring, bc at 2 and 3 ranks as the tools' steps (tools/gen_proto_coll.py: point-to-point nodes,
        a step's sends waited for once - ASTRA-sim's own collectives never wait for a sender's release, which made
        RDMA's small collectives 35-41% too fast: runs_astra/20261027_1441, gen_coll), COUNT back to back, the
        slowest rank's finish / COUNT. Measured inputs (as run_val_an.py C): Loom's copy engine (compute nodes:
        PT_NS per step's first copy, the rank's submit per further one), the CPU's reductions (compute nodes,
        reduce_bench), links at the measured rates (two-way / 3-rank for ag, a2a, rs, ar_ring; the link's for bc).
        Compute nodes: roofline, peak-perf 0.001 TFLOP/s = 1 op per ns                                         (Fig 9)
NOWAIT=1 (2026-10-27, owner: both versions, "so that we can validate"): E5 only, the tools WITHOUT --acked-step
(gen_proto_coll.py --nowait), 100 collectives per run (the last sends' release, which nothing waits for, < 1%); compared
with the no-wait measurements of NOWAIT_MEAS=<e5_ptdma session> (variants nwfid_<n> / nwfidst_<n> / hostf_<n>) when given,
else printed next to the wait version's ASTRA-sim times (runs_astra/current).
STAGES=1 (2026-10-27, owner: "fix the model"): NO fitted constant; the model is configured from the measured stages of the
prototype's 8 B breakdown (Fig 8 d, e2/20261025_2045_breakdown/stages.tsv): the network (stack, wire, switch) one way =
the links' delay (half per link), a PCIe write (store / doorbell / landing) and RDMA's payload read = their stage times.
(The fitted link delay also carried PCIe time, which RDMA's ACK then paid a second time: completion 7.98 vs 7.24 us.)
REDSHIFT=<e5_ptdma session> (2026-10-27 evening, owner: the hardware measurements the model lacked; run_redshift_20261027.sh,
WITH the per-step wait): (1) the reductions of rs / ar_ring = the reduce_cpu times measured inside that collective, rank
count and system (median per call and length, median over ranks), instead of reduce_bench; (2) the 3-rank link rate per
transfer size b from the extra time of the 3-rank pattern, D(b) = t(shift, 3 ranks) - t(ag, 2 ranks), both measured in that
session: r3(b) = b / (b / r2 + D(b)) (r2 = the two-way rate; D <= 0 -> r2), interpolated in log2(b) between the measured
sizes; a collective uses b = its message: S (ag), S / 3 (a2a, rs, ar_ring).
Measured data as run_val_an.py. Writes <out>/compare.tsv (the format plot_strips / plot_coll_ratio read) + REPORT.txt.
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I run_val_astra.py [out dir]" """
import json, os, re, subprocess, sys, time, hashlib
from concurrent.futures import ThreadPoolExecutor

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_val_an as V   # config writer, measured data, sizes, measured rates

E = '/scratch/harshanavkis/loom-proj/e8-astrasim'
A = '/scratch/harshanavkis/loom-proj/astra-sim-fresh'
BIN = f'{A}/build/astra_analytical/build/bin/AstraSim_Analytical_Loom'
HDR = f'{A}/astra-sim/network_frontend/analytical/include/loom/LoomNet.hh'
MEM = f'{A}/examples/remote_memory/analytical/no_memory_expansion.json'
NOWAIT = os.environ.get('NOWAIT') == '1'
COUNT = 100 if NOWAIT else 10
STAGES_TSV = os.environ.get('STAGES_TSV', '/home/harshanavkis/loom-experiments/e2/20261025_2045_breakdown/stages.tsv')   # 2026-10-28: override
CTYPE = {'ag': 'ALL_GATHER', 'a2a': 'ALL_TO_ALL', 'rs': 'REDUCE_SCATTER', 'ar_ring': 'ALL_REDUCE'}
SYSCFG = {'scheduling-policy': 'FIFO', 'endpoint-delay': 0, 'active-chunks-per-dimension': 1, 'preferred-dataset-splits': 1,
          'collective-optimization': 'localBWAware', 'local-mem-bw': 4800, 'boost-mode': 0,
          'roofline-enabled': 1, 'peak-perf': 0.001}   # compute nodes: num_ops = ns
E2SIZES = (0, 64, 256, 1024, 4096, 16384, 65536)
E1SIZES = (4096, 8192, 16384, 65536, 262144, 1048576, 4194304, 16777216, 67108864)


def md5(p):
    return hashlib.md5(open(p, 'rb').read()).hexdigest()[:8]


def gen(script, *a):
    subprocess.run([sys.executable, '-I', f'{E}/tools/{script}', *map(str, a)], check=True, capture_output=True)


def main():
    out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else f'{HERE}/runs_astra/{time.strftime("%Y%m%d_%H%M")}')
    os.makedirs(f'{out}/logs', exist_ok=True)
    sysj = {}
    for alg in ('direct', 'ring'):
        j = dict(SYSCFG, **{f'{c}-implementation': ['direct'] for c in ('all-gather', 'reduce-scatter', 'all-to-all')},
                 **{'all-reduce-implementation': [alg]})
        sysj[alg] = f'{out}/system_{alg}.json'
        json.dump(j, open(sysj[alg], 'w'), indent=1)

    def sim(cfg, wl, name, alg='direct'):   # -> finish ns per rank
        args = [BIN, f'--workload-configuration={wl}', f'--system-configuration={sysj[alg]}',
                f'--remote-memory-configuration={MEM}', f'--network-configuration={cfg}']
        r = subprocess.run(args, capture_output=True, text=True, env=dict(os.environ, ASTRA_CONCURRENT_SENDS='1'))
        open(f'{out}/logs/{name}.log', 'w').write(' '.join(args) + '\n' + r.stdout + r.stderr)
        fin = {int(m[1]): int(m[2]) for m in re.finditer(r'^loom_rank (\d+) .* finished_ns (\d+)', r.stdout, re.M)}
        if r.returncode or not fin:
            raise RuntimeError(f'{name}: exit {r.returncode} (log {out}/logs/{name}.log)')
        return fin

    # ---- workloads
    for s in E2SIZES:
        gen('gen_p2p.py', f'{out}/wl/e2_{s}', max(s, 8), 1)
    for s in E1SIZES:
        gen('gen_p2p.py', f'{out}/wl/e1_{s}', s, min((64 << 20) // s, 1024), '--ack')
    shapes = {k: V.e4_shape(*k) for k in V.E4PTS}
    for (op, t), (n, b) in shapes.items():
        gen('gen_p2p.py', f'{out}/wl/e4_{op}_{t}', b, n)
    red = f'{out}/reduce_ns.json'
    json.dump({str(k): v for k, v in V.reduce_ns().items()}, open(red, 'w'))
    RS = os.environ.get('REDSHIFT')
    VN = lambda sy, n: f'stepfid_{n}' if sy == 'loom' else f'hoststepf_{n}'   # the session's variant names

    def rs_prefix(sy, n, c, s):   # the point's log prefix (first passing try, as table.py)
        for suf in ('', '_retry', '_try2', '_try3'):
            q = f'{RS}/{VN(sy, n)}{suf}_{c}_{s}'
            if os.path.exists(q + '.r0.log') and 'PASS' in open(q + '.r0.log').read():
                return q
        raise RuntimeError(f'REDSHIFT: no passing {sy} {n} {c} {s} in {RS}')

    # REDSHIFT_AGG (2026-10-28, owner): how the ranks' reduction times combine; median (default, the 10-27 paper run) or max
    # (a step waits for its slowest rank: on contended hosts one rank reduces slower than the other)
    AGG = os.environ.get('REDSHIFT_AGG', 'median')

    def red_insitu(sy, n, c, s):   # {bytes: ns}: median (or max, REDSHIFT_AGG) over ranks of each rank's median per call
        per = {}
        for k in range(n):
            for m in re.finditer(r'^rank \d+ reduce (\d+) B: \d+ calls, median (\S+) ns', open(f'{rs_prefix(sy, n, c, s)}.r{k}.log').read(), re.M):
                per.setdefault(int(m[1]), []).append(float(m[2]))
        import statistics
        return {b: (max(v) if AGG == 'max' else statistics.median(v)) for b, v in per.items()}
    for sy in ('loom', 'rdma'):
        for n in (2, 3):
            eng = ['--pt', V.PT_NS, '--sub', ','.join(str(V.SUB_NS[x]) for x in V.RANK_SUB[n])] if sy == 'loom' else []
            for c in V.COLLS:
                for s in V.E5SIZES:
                    rd = red
                    if RS and c in ('rs', 'ar_ring'):
                        rd = f'{out}/reduce_{sy}_{c}_n{n}_s{s}.json'
                        json.dump({str(b): v for b, v in red_insitu(sy, n, c, s).items()}, open(rd, 'w'))
                    gen('gen_proto_coll.py', f'{out}/wl/{sy}_{c}_n{n}_s{s}', n, c, s, COUNT, *eng, '--red', rd,
                        *(['--nowait'] if NOWAIT else []))

    # ---- the one fitted constant: the link delay so that ASTRA-sim's Loom 8 B one-way = E2's measured 8 B store
    m2 = V.meas_e2()
    want = m2[('stores', 0)][0]
    if os.environ.get('STAGES', '1') == '1':   # the measured stages instead (no fit; default since owner 10-27: "fix the model")
        st = {(l.split('\t')[0], l.split('\t')[1], l.split('\t')[2]): float(l.split('\t')[5]) - float(l.split('\t')[4])
              for l in open(STAGES_TSV).read().splitlines()[1:]}
        V.COMMON.update({'PCIE_WR_HOST_NS': f"{st[('loom', 'receiver', 'stores reach the switch')]:.0f}",
                         'PCIE_DB_HOST_NS': f"{st[('rdma', 'receiver', 'doorbell')]:.0f}",
                         'PCIE_RD_HOST_NS': f"{st[('rdma', 'receiver', 'NIC reads payload')]:.0f}"})
        s0 = sim(V.config(out, 'loom_fit0', 0), f'{out}/wl/e2_0/p2p', 'fit0')[1] / 1e3
        d = st[('rdma', 'receiver', 'network stack, wire, switch')] / 2
    else:
        s0 = sim(V.config(out, 'loom_fit0', 0), f'{out}/wl/e2_0/p2p', 'fit0')[1] / 1e3
        d = (want - s0) * 1e3 / 2                         # ns per link, two links in the path
    cfg = {sy: V.config(out, sy, d) for sy in ('loom', 'rdma')}
    s1 = sim(cfg['loom'], f'{out}/wl/e2_0/p2p', 'fit1')[1] / 1e3
    tw = V.two_way_gbs()
    perm = {sy: V.perm_gbs(sy) for sy in ('loom', 'rdma')}
    # IDEAL_LINK=1 (2026-10-27 evening, owner: "for the model use the ideal values i.e. 100Gbps bidirectional; we should fix the
    # bidirectional case in the rtl"): every link at its full payload rate in both directions; the two-way / multi-QP loss is a
    # defect of the prototype's RoCE stack (bidir/20261027_1738_qpcurve), not of either system
    ideal = os.environ.get('IDEAL_LINK', '1') == '1'
    # IDEAL_GBS (2026-10-28): the ideal both-way rate (default the link's 12.25; 12.00 counts the reverse ACK bytes, 1 per packet)
    ig = float(os.environ.get('IDEAL_GBS', V.LINE_GBS))
    rate = lambda sy, n, c: V.LINE_GBS if c == 'bc' else ig if ideal else tw if n == 2 else perm[sy]
    # HOSTCAP3 (2026-11-01, owner: "model clara's cap"): 'sys:host:GB/s,...' = a host's link rate in the 3-rank two-way
    # collectives (every card sends and lands at once): clara (host 2) sends only ~10.1-10.3 GB/s while it lands (node-1
    # memory ~20 GB/s of traffic, membw/20261101_0123_mt.log; MEASURED both ways in bidir/20261101_*_lpairbw/_pairbw/_clara);
    # bc (clara only lands) keeps the link
    hcap = {}
    for x in filter(None, os.environ.get('HOSTCAP3', '').split(',')):
        sy, h, g = x.split(':')
        hcap.setdefault(sy, {})[int(h)] = 100 * float(g) / V.LINE_GBS
    ccfg = {(sy, n, c): V.config(out, f'{sy}_n{n}_{c}', d, n, 100 * rate(sy, n, c) / V.LINE_GBS,
                                 hcap.get(sy) if n == 3 and c == 'tw' else None)
            for sy in ('loom', 'rdma') for n in (2, 3) for c in ('bc', 'tw')}
    r3cfg, r3log = {}, []
    if RS and os.environ.get('REDSHIFT_RATE', '1') != '0' and not ideal:   # REDSHIFT_RATE=0: the reductions only (10-27: the rate by size
        # made 3 ranks worse - a fixed extra time at small sizes reads as a lost rate)
        import math
        for sy in ('loom', 'rdma'):
            pts = []
            D0 = 0.0
            if os.environ.get('REDSHIFT_RATE') == '2':   # 10-27 (owner: "how do we fix it"): only the size-dependent part
                # of the extra time is a lost rate; its fixed part (the extra at the smallest size) is not
                D0 = (V.TB.median_ci(V.TB.first_runs([RS], VN(sy, 3), 'shift', V.E5SIZES[0]))[0]
                      - V.TB.median_ci(V.TB.first_runs([RS], VN(sy, 2), 'ag', V.E5SIZES[0]))[0])
            for S in V.E5SIZES:
                t3 = V.TB.median_ci(V.TB.first_runs([RS], VN(sy, 3), 'shift', S))[0]
                t2 = V.TB.median_ci(V.TB.first_runs([RS], VN(sy, 2), 'ag', S))[0]
                D = max(0.0, t3 - t2 - D0)
                pts.append((math.log2(S), S / (S / (tw * 1e3) + D) / 1e3))
                r3log.append(f'{sy} {S}: shift3 {t3:.2f} ag2 {t2:.2f} us -> D {D:.2f} us, r3 {pts[-1][1]:.2f} GB/s')

            def r3(b, pts=pts):
                x = math.log2(max(b, 1))
                if x <= pts[0][0]: return pts[0][1]
                for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
                    if x <= x1: return y0 + (y1 - y0) * (x - x0) / (x1 - x0)
                return pts[-1][1]
            for c in ('ag', 'a2a', 'rs', 'ar_ring'):
                for S in V.E5SIZES:
                    g = r3(S if c == 'ag' else S / 3)
                    r3cfg[(sy, c, S)] = V.config(out, f'{sy}_n3_{c}_{S}', d, 3, 100 * g / V.LINE_GBS)

    jobs = {}
    with ThreadPoolExecutor(32) as ex:
        for sy in ('loom', 'rdma'):
            for s in () if NOWAIT else E2SIZES:
                jobs[('e2', sy, s)] = ex.submit(sim, cfg[sy], f'{out}/wl/e2_{s}/p2p', f'e2_{sy}_{s}')
            for s in () if NOWAIT else E1SIZES:
                jobs[('e1', sy, s)] = ex.submit(sim, cfg[sy], f'{out}/wl/e1_{s}/p2p', f'e1_{sy}_{s}')
            for op, t in () if NOWAIT else V.E4PTS:
                jobs[('e4', sy, (op, t))] = ex.submit(sim, cfg[sy], f'{out}/wl/e4_{op}_{t}/p2p', f'e4_{sy}_{op}_{t}')
            for n in (2, 3):
                for c in V.COLLS:
                    for s in V.E5SIZES:
                        jobs[('e5', sy, n, c, s)] = ex.submit(sim, r3cfg.get((sy, c, s)) if n == 3 and (sy, c, s) in r3cfg else ccfg[(sy, n, 'bc' if c == 'bc' else 'tw')],
                                                              f'{out}/wl/{sy}_{c}_n{n}_s{s}/coll', f'e5_{sy}_{c}_n{n}_s{s}')
        res = {k: j.result() for k, j in jobs.items()}

    tsv = ['exp\tsystem\tpoint\tmetric\tmeasured\tmodel\terr_pct']
    row = lambda exp, sy, pt, met, me, mo: tsv.append(f'{exp}\t{sy}\t{pt}\t{met}\t{me:.3f}\t{mo:.3f}\t{V.err(mo, me):+.1f}')
    rep = [f'# ASTRA-sim (AstraSim_Analytical_Loom md5 {md5(BIN)}, LoomNet.hh md5 {md5(HDR)}) vs prototype, {time.strftime("%Y-%m-%d %H:%M")}'
           + (f'; STAGES: measured breakdown {STAGES_TSV}, PCIe {V.COMMON["PCIE_WR_HOST_NS"]} / {V.COMMON["PCIE_DB_HOST_NS"]} / {V.COMMON["PCIE_RD_HOST_NS"]} ns, no fit' if os.environ.get('STAGES', '1') == '1' else ''),
           f'# fitted: link delay {d:.0f} ns per link, so that Loom 8 B one-way = {want:.2f} us measured (sim with 0 delay '
           f'{s0:.2f} us -> {s1:.2f} us); collectives: two-way {tw:.2f} GB/s, 3 ranks {perm["loom"]:.2f} / {perm["rdma"]:.2f} '
           f'(Loom / RDMA), bc the link {V.LINE_GBS:.2f}; Loom engine {V.PT_NS} ns + submits {V.SUB_NS}; reductions {V.REDB}; '
           f'{COUNT} collectives per run; configs + system json in {out}'
           + (f'; HOSTCAP3 {os.environ["HOSTCAP3"]} (GB/s per host link, 3-rank two-way collectives)' if hcap else ''),
           *(['# REDSHIFT ' + RS + ': in-place reductions; 3-rank rate by size:'] + ['#   ' + x for x in r3log] if RS else []),
           '\nE2 one-way, us (measured median of 4,000; ASTRA-sim)']
    if NOWAIT:
        return nowait_report(out, res, rep)
    for s in E2SIZES:
        ml, mr = res[('e2', 'loom', s)][1] / 1e3, res[('e2', 'rdma', s)][1] / 1e3
        st, pt, rd = (m2[(k, s)][0] for k in ('stores', 'ptdma', 'rdma'))
        rep.append(f'{s:>6}  stores {st:7.2f} PTDMA {pt:7.2f} Loom sim {ml:7.2f} ({V.err(ml, st):+5.1f}% / {V.err(ml, pt):+5.1f}%)'
                   f' | RDMA {rd:7.2f} sim {mr:7.2f} ({V.err(mr, rd):+5.1f}%)')
        row('e2', 'loom_stores', s, 'oneway_us', st, ml); row('e2', 'loom_ptdma', s, 'oneway_us', pt, ml); row('e2', 'rdma', s, 'oneway_us', rd, mr)
    m1 = V.meas_e1()
    rep.append('\nE1 GB/s up to the receiver\'s ack (measured median of 10 runs; ASTRA-sim)')
    for s in E1SIZES:
        nb = min((64 << 20) // s, 1024) * s
        ml, mr = nb / res[('e1', 'loom', s)][0], nb / res[('e1', 'rdma', s)][0]
        a, b = m1[('loom', s)][0], m1[('rdma', s)][0]
        rep.append(f'{s:>9}  Loom {a:6.2f} sim {ml:6.2f} ({V.err(ml, a):+5.1f}%)   RDMA {b:6.2f} sim {mr:6.2f} ({V.err(mr, b):+5.1f}%)')
        row('e1', 'loom', s, 'gbps', a, ml); row('e1', 'rdma', s, 'gbps', b, mr)
    m4, lf, rf = V.meas_e4()
    rep.append(f'\nE4 us (measured median of 21 runs; ASTRA-sim); measured delivered = ack back - flag one-way ({lf:.2f} / {rf:.2f})')
    for k in V.E4PTS:
        L, O = m4[('loom', k)], m4[('ordered', k)]
        rl, rr = res[('e4', 'loom', k)], res[('e4', 'rdma', k)]
        mod = {'loom': dict(free=rl[0] / 1e3, deliv=rl[1] / 1e3), 'ordered': dict(free=rr[0] / 1e3, deliv=rr[1] / 1e3)}
        rep.append(f'{k[0]} {k[1]:>3} ({shapes[k][0]} x {shapes[k][1]} B): Loom free {L["free"]:7.1f}/{mod["loom"]["free"]:7.1f} '
                   f'deliv {L["deliv"]:7.1f}/{mod["loom"]["deliv"]:7.1f} ({V.err(mod["loom"]["deliv"], L["deliv"]):+5.1f}%) | RDMA free '
                   f'{O["free"]:7.1f}/{mod["ordered"]["free"]:7.1f} deliv {O["deliv"]:7.1f}/{mod["ordered"]["deliv"]:7.1f} '
                   f'({V.err(mod["ordered"]["deliv"], O["deliv"]):+5.1f}%)')
        for v, M in (('loom', L), ('ordered', O)):
            for met in ('free', 'deliv'):
                row('e4', v, f'{k[0]}_{k[1]}', met, M[met], mod[v][met])
    m5 = V.meas_e5()
    rep.append('\nE5 us per collective (measured median of 10 runs, slowest rank; ASTRA-sim)')
    for n in (2, 3):
        for c in V.COLLS:
            for s in V.E5SIZES:
                ml, mr = (max(res[('e5', sy, n, c, s)].values()) / COUNT / 1e3 for sy in ('loom', 'rdma'))
                a, b = m5[('loom', n, c, s)], m5[('rdma', n, c, s)]
                rep.append(f'{n} {c:>7} {s:>9}  Loom {a:8.2f} sim {ml:8.2f} ({V.err(ml, a):+5.1f}%)   RDMA {b:8.2f} sim {mr:8.2f} '
                           f'({V.err(mr, b):+5.1f}%)   ratio meas {b / a:.2f} sim {mr / ml:.2f}')
                exn = 'e5' if n == 2 else f'e5n{n}'
                row(exn, 'loom', f'{c}_{s}', 'us', a, ml); row(exn, 'rdma', f'{c}_{s}', 'us', b, mr)
    open(f'{out}/compare.tsv', 'w').write('\n'.join(tsv) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


def nowait_report(out, res, rep):
    sim = {k[1:]: max(v.values()) / COUNT / 1e3 for k, v in res.items() if k[0] == 'e5'}
    wait = {}
    for l in open(f'{HERE}/runs_astra/current/compare.tsv').read().splitlines()[1:]:
        exp, sy, pt, met, _, mo, _ = l.split('\t')
        if exp in ('e5', 'e5n3'):
            c, s = pt.rsplit('_', 1)
            wait[(sy, 2 if exp == 'e5' else 3, c, int(s))] = float(mo)
    meas = None
    if os.environ.get('NOWAIT_MEAS'):
        V.E5SESS = {2: [os.environ['NOWAIT_MEAS']], 3: [os.environ['NOWAIT_MEAS']]}
        V.E5V = {'loom': lambda n, c: f'nwfidst_{n}' if c == 'bc' else f'nwfid_{n}', 'rdma': lambda n, c: f'hostf_{n}'}
        meas = V.meas_e5()
    rep[0] = rep[0].replace('vs prototype', 'NO-WAIT version' + (' vs prototype' if meas else ''))
    tsv = ['exp\tsystem\tpoint\tmetric\tmeasured\tmodel\terr_pct']
    rep.append('\nE5 NO WAIT, us per collective (ASTRA-sim; ' + ('measured median of 10 runs, slowest rank' if meas else
               'next to the WAIT version\'s ASTRA-sim times, runs_astra/current') + ')')
    for n in (2, 3):
        for c in V.COLLS:
            for s in V.E5SIZES:
                ml, mr = sim[('loom', n, c, s)], sim[('rdma', n, c, s)]
                wl, wr = wait[('loom', n, c, s)], wait[('rdma', n, c, s)]
                line = (f'{n} {c:>7} {s:>9}  sim no-wait Loom {ml:8.2f} RDMA {mr:8.2f} ratio {mr / ml:.2f}   '
                        f'(wait: Loom {wl:8.2f} RDMA {wr:8.2f} ratio {wr / wl:.2f})')
                if meas:
                    a, b = meas[('loom', n, c, s)], meas[('rdma', n, c, s)]
                    line += f'   measured Loom {a:8.2f} ({V.err(ml, a):+5.1f}%) RDMA {b:8.2f} ({V.err(mr, b):+5.1f}%) ratio {b / a:.2f}'
                    exn = 'e5' if n == 2 else f'e5n{n}'
                    tsv.append(f'{exn}\tloom\t{c}_{s}\tus\t{a:.3f}\t{ml:.3f}\t{V.err(ml, a):+.1f}')
                    tsv.append(f'{exn}\trdma\t{c}_{s}\tus\t{b:.3f}\t{mr:.3f}\t{V.err(mr, b):+.1f}')
                rep.append(line)
    if meas:
        open(f'{out}/compare.tsv', 'w').write('\n'.join(tsv) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


if __name__ == '__main__':
    main()
