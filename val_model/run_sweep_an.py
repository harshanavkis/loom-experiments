#!/usr/bin/env python3
"""ANALYTICAL MODEL (LoomNet, e8-astrasim/ANALYTICAL.md): copy of run_sweep.py with an_replay and
AstraSim_Analytical_Loom instead of the ns-3 binaries; same configs, points and workloads.
Link-rate sweep in the at-scale model (owner 2026-10-20: approved; PCIe scaled with the link; with the all-to-all).

  python3 -I run_sweep.py [out dir]          (run inside the e8 nix shell for the ASTRA-sim binary's libraries)

Model = the at-scale configs unchanged (e8/clusters/n16/{rdma,loom}.txt: the NIC model with steve's H200 + CX-7 host
interaction, GPU stores for Loom at 1 GHz, MTU 4096, ~300 ns per switch: host links 155 ns), changing only
  - the link rate: 100, 200, 400, 800, 1600 Gbps
  - the GPU's PCIe link with it (assumption): Gen5 x16 57.6 GB/s up to 400 Gbps, Gen6 115.2 at 800, Gen7 230.4 at 1600
    (each generation doubles the rate; computed), plus one Gen5 point at 800 Gbps that shows the PCIe cap.
Experiments (both systems):
  p2p  two GPUs (one per server) on one switch, run with proto-replay (val_model/bin):
       latency: one message (8 B .. 64 KiB) + an 8 B signal write, until the receiver sees the signal
       stream:  N = min(64 MiB / S, 1024) messages of S (4 KiB, 64 KiB, 1 MiB) + the signal, then the receiver's 8 B
                acknowledgement; until the sender has the ack (RDMA: and every completion); GB/s = N * S / time
  a2a  16 GPUs (2 servers of 8, NVLink inside, one switch): all-to-all, 16 KiB per GPU (the at-scale workload
       e8/coll/wl/ALL_TO_ALL_n16_s16384), ASTRA-sim + ns-3 (as run_ns3.sh), time = the last GPU's finish.
Sensitivity (owner 2026-10-21, new Fig 13): at 400 Gbps (Gen5), one parameter at a time, both systems:
  pcie<k>   the GPU's PCIe latencies (doorbell/store, NIC read, write: 645 / 1350 / 645 ns measured) x k, k = 0 .. 0.75
            (owner 2026-10-22: the measured values are the highest; lower until RDMA breaks even - it never does: k = 0)
  stack<s>  the network stack (RoCE transport, MAC, PHY: the NIC's 260 / 590 ns, which Loom reuses) x s, s = 0.25 .. 2;
            Loom keeps its own 21 / 7 cycles on top
  gpuw<k>   (owner 2026-10-22, replaces stack<s> in the figure) RDMA's GPU work x k, k = 0 .. 0.75: its copy into the
            registered buffer + DeepEP's post call per message (all-to-all: the configs' staging copy; it has no post call);
            Loom's stores unchanged
  pipe<k>   Loom's own pipelines (21 / 7 cycles at 1 GHz) x k, k = 4 .. 256 (pipe1 = the 400 point); RDMA unchanged
Writes <out>/sweep.tsv (exp, system, rate_point, size, value, unit) and REPORT.txt."""
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

H = os.path.expanduser('~/loom-experiments')
E = '/scratch/harshanavkis/loom-proj/e8-astrasim'
REPO = '/scratch/harshanavkis/loom-proj/astra-sim-fresh'
N3 = f'{REPO}/extern/network_backend/ns-3'
ASTRA = f'{REPO}/build/astra_analytical/build/bin/AstraSim_Analytical_Loom'
REPLAY = '/scratch/harshanavkis/loom-proj/e8-astrasim/bin/an_replay'
SCALES = (0.25, 0.5, 1.5, 2)                   # x 1 = the 400 Gbps point
PCIE_LAT = {'PCIE_RD_GPU_NS': 1350, 'PCIE_DB_GPU_NS': 645, 'PCIE_WR_GPU_NS': 645}
STACK = {'NIC_TX_NS': 260, 'NIC_RX_NS': 590}
LOOM_PIPE = {'NIC_TX_NS': 21, 'NIC_RX_NS': 7}   # Loom's own pipelines (RTL cycles at 1 ns), on top of the stack
# (tag, Gbps, PCIe GB/s, overrides(system) -> {config key: value})
POINTS = tuple((t, g, p, lambda sy: {}) for t, g, p in (('100', 100, 57.6), ('200', 200, 57.6), ('400', 400, 57.6),
                                                        ('800', 800, 115.2), ('1600', 1600, 230.4), ('800gen5', 800, 57.6)))
PCIE_SCALES = (0, 0.125, 0.25, 0.5, 0.75)
POINTS += tuple((f'pcie{k:g}', 400, 57.6, lambda sy, k=k: {key: v * k for key, v in PCIE_LAT.items()}) for k in PCIE_SCALES)
POINTS += tuple((f'stack{k:g}', 400, 57.6, lambda sy, k=k: {key: v * k + (LOOM_PIPE[key] if sy == 'loom' else 0)
                                                               for key, v in STACK.items()}) for k in SCALES)
GPUW_SCALES = (0, 0.25, 0.5, 0.75)
POINTS += tuple((f'gpuw{k:g}', 400, 57.6, lambda sy, k=k: ({'STAGE_COPY': f'{2400 / k:g} 524288' if k else '0 0'}
                                                          if sy == 'rdma' else {})) for k in GPUW_SCALES)
def gpu_scale(tag, sy):
    return float(tag[4:]) if sy == 'rdma' and tag.startswith('gpuw') else 1.0
# 2026-10-22 (owner, plan B): Loom's own pipelines (21 / 7 cycles) x k at 400 Gbps, RDMA unchanged; break-even point
PIPE_SCALES = (4, 16, 64, 128, 256)
POINTS += tuple((f'pipe{k:g}', 400, 57.6, lambda sy, k=k: {key: v + LOOM_PIPE[key] * k for key, v in STACK.items()}
                 if sy == 'loom' else {}) for k in PIPE_SCALES)
LAT = (0, 64, 256, 1024, 4096, 16384, 65536)
# 2026-10-22 (owner): the GPU's measured work per message before its first PCIe transaction, on by default (GPU_TERMS=0:
# off, as before): RDMA = DeepEP's post call, 2.56 us (median of 2.50 / 2.56 / 2.59, deepep_post.cu --test lat, 8 B and
# 7 KiB alike); Loom = one warp's stores + release-store signal, 0.71 us (latency/store_issue.cu, 8 B to host-mapped
# memory over PCIe; the model books the bytes on PCIe itself). MEASURED on steve (H200). Single messages only; the
# all-to-all (NCCL-style collective) has no GPU term.
GPU_POST_NS = {'rdma': 2560, 'loom': 710} if os.environ.get('GPU_TERMS', '1') != '0' else {'rdma': 0, 'loom': 0}
# RDMA also copies the message into its registered buffer first (DeepEP send buffer, NCCL buffer slot): the cluster
# configs' STAGE_COPY (bytes at 2.4 TB/s, H200 spec; no fixed latency, owner 2026-10-26: was 350 ns) - an_replay has no
# frontend, so it is added here.
STAGE_BPNS = 2400.0
def gpu_ns(sy, size):
    if sy == 'rdma' and GPU_POST_NS['rdma']:
        return GPU_POST_NS['rdma'] + size / STAGE_BPNS
    return GPU_POST_NS[sy]
STREAM = (4096, 65536, 1 << 20)


def config(out, name, sysname, gbps, pcie, topo, gps, over=None):
    over = over or {}
    lines = []
    for l in open(f'{E}/e8/clusters/n16/{sysname}.txt'):
        k = l.split()[0] if l.split() else ''
        if k in ('TOPOLOGY_FILE', 'PCIE_LINK_GBPS', 'GPUS_PER_SERVER') or k in over:
            continue
        if k in ('KMAX_MAP', 'KMIN_MAP', 'PMAX_MAP'):   # ns-3 asserts an entry per link speed; congestion control is off
            v = l.split()                                # (CC_MODE 12), so 800 / 1600 Gbps take the 2400 Gbps values
            pairs = dict(zip(v[2::2], v[3::2]))
            for r in ('800000000000', '1600000000000'):
                pairs.setdefault(r, pairs['2400000000000'])
            ks = sorted(pairs, key=int)
            lines.append(f'{k} {len(ks)} ' + ' '.join(f'{x} {pairs[x]}' for x in ks))
            continue
        m = re.match(r'^((TRACE_OUTPUT|FCT_OUTPUT|PFC_OUTPUT)_FILE|QLEN_MON_FILE) .*/([^/]+)$', l.rstrip('\n'))
        lines.append(f'{m[1]} {out}/{name}_{m[3]}' if m else l.rstrip('\n'))
    lines += [f'TOPOLOGY_FILE {topo}', f'PCIE_LINK_GBPS {pcie}', f'GPUS_PER_SERVER {gps}']
    lines += [f'{k} {v}' if isinstance(v, str) else f'{k} {v:g}' for k, v in over.items()]
    p = f'{out}/{name}.txt'
    open(p, 'w').write('\n'.join(lines) + '\n')
    return p


def replay(cfg, flows, out, name):
    rf, of = f'{out}/runs/{name}.flow', f'{out}/runs/{name}.out'
    open(rf, 'w').write('\n'.join(flows) + '\n')
    r = subprocess.run([REPLAY, cfg, rf, of], capture_output=True, text=True)
    open(f'{out}/runs/{name}.log', 'w').write(r.stdout + r.stderr)
    res = {}
    for l in open(of):
        v = l.split()
        res[int(v[1])] = dict(posted=int(v[3]), last=int(v[4]), sig=int(v[5]), cqe=int(v[6]))
    return res


def fl(i, src, dst, n, b, when='start 0'):
    return f'flow {i} {src} {dst} 0 {n} {b} 1 0 0 {when}'


def a2a(cfg, out, name):
    log = f'{out}/runs/{name}.log'
    cmd = [ASTRA, f'--workload-configuration={E}/e8/coll/wl/ALL_TO_ALL_n16_s16384/coll',
           f'--system-configuration={E}/e8/cfg/system_nccl.json', f'--network-configuration={cfg}',
           f'--remote-memory-configuration={REPO}/examples/remote_memory/analytical/no_memory_expansion.json',
           '--comm-group-configuration=empty']
    r = subprocess.run(cmd, capture_output=True, text=True, timeout=21600)
    open(log, 'w').write(r.stdout + r.stderr)
    fin = [int(m[1]) for m in re.finditer(r'loom_rank \d+ .* finished_ns (\d+)', r.stdout + r.stderr)]
    return max(fin) / 1e3 if len(fin) == 16 else None


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else f'{H}/val_model/sweep_an/{time.strftime("%Y%m%d_%H%M")}'
    os.makedirs(f'{out}/runs', exist_ok=True)
    jobs = {}
    with ThreadPoolExecutor(16) as ex:
        for tag, gbps, pcie, ov in POINTS:
            t2 = f'{out}/topo2_{tag}.txt'
            open(t2, 'w').write(f'3 1 2\n2\n0 2 {gbps}Gbps 0.000155ms 0\n1 2 {gbps}Gbps 0.000155ms 0\n')
            t16 = f'{out}/topo16_{tag}.txt'
            open(t16, 'w').write(open(f'{E}/e8/clusters/n16/topo.txt').read().replace('400Gbps', f'{gbps}Gbps'))
            for sy in ('rdma', 'loom'):
                c2 = config(out, f'p2p_{sy}_{tag}', sy, gbps, pcie, t2, 1, ov(sy))
                c16 = config(out, f'a2a_{sy}_{tag}', sy, gbps, pcie, t16, 8, ov(sy))
                for s in LAT:
                    jobs[('lat', sy, tag, s)] = ex.submit(replay, c2, [fl(0, 0, 1, 1 if s else 0, s, f'start {gpu_ns(sy, s) * gpu_scale(tag, sy):.0f}')],
                                                          out, f'lat_{sy}_{tag}_{s}')
                for s in STREAM:
                    n = min((64 << 20) // s, 1024)
                    jobs[('stream', sy, tag, s)] = ex.submit(replay, c2, [fl(0, 0, 1, n, s), fl(1, 1, 0, 0, 0, 'after 0')],
                                                             out, f'stream_{sy}_{tag}_{s}')
                jobs[('a2a', sy, tag, 16384)] = ex.submit(a2a, c16, out, f'a2a_{sy}_{tag}')
        res = {k: j.result() for k, j in jobs.items()}
    rows, rep = ['exp\tsystem\tpoint\tsize\tvalue\tunit'], []
    for tag, gbps, pcie, ov in POINTS:
        rep.append(f'\n{tag}: {gbps} Gbps, PCIe {pcie} GB/s, {ov("rdma") or "nominal"} (Loom {ov("loom") or "nominal"}) (model)')
        for s in LAT:
            v = {sy: res[('lat', sy, tag, s)][0]['sig'] / 1e3 for sy in ('rdma', 'loom')}
            rows += [f'lat\t{sy}\t{tag}\t{s}\t{v[sy]:.3f}\tus' for sy in v]
            rep.append(f'  latency {s:>6} B: RDMA {v["rdma"]:8.2f} Loom {v["loom"]:8.2f} us  RDMA/Loom {v["rdma"] / v["loom"]:.2f}')
        for s in STREAM:
            n = min((64 << 20) // s, 1024)
            v = {}
            for sy in ('rdma', 'loom'):
                r = res[('stream', sy, tag, s)]
                end = max(r[1]['sig'], r[0]['cqe']) if sy == 'rdma' else r[1]['sig']
                v[sy] = n * s / end
            rows += [f'stream\t{sy}\t{tag}\t{s}\t{v[sy]:.3f}\tGB/s' for sy in v]
            rep.append(f'  stream {s:>8} B: RDMA {v["rdma"]:7.2f} Loom {v["loom"]:7.2f} GB/s  Loom/RDMA {v["loom"] / v["rdma"]:.2f}')
        v = {sy: res[('a2a', sy, tag, 16384)] for sy in ('rdma', 'loom')}
        rows += [f'a2a\t{sy}\t{tag}\t16384\t{v[sy]:.3f}\tus' for sy in v if v[sy]]
        if all(v.values()):
            rep.append(f'  all-to-all 16 GPUs 16 KiB: RDMA {v["rdma"]:.2f} Loom {v["loom"]:.2f} us  RDMA/Loom {v["rdma"] / v["loom"]:.2f}')
    open(f'{out}/sweep.tsv', 'w').write('\n'.join(rows) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


if __name__ == '__main__':
    # 2026-10-27 (owner: every experiment on the ASTRA-sim layer): this driver uses a hand-written replayer; the
    # default is run_sweep_astra.py. Its helpers stay importable (the ASTRA-sim drivers reuse its configs).
    if os.environ.get('ALLOW_REPLAYER') != '1':
        sys.exit('run_sweep_an.py is retired (hand-written replayer): use run_sweep_astra.py, or ALLOW_REPLAYER=1 to rerun it')
    main()
