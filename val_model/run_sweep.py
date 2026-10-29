#!/usr/bin/env python3
"""Link-rate sweep in the at-scale model (owner 2026-10-20: approved; PCIe scaled with the link; with the all-to-all).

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
Writes <out>/sweep.tsv (exp, system, rate_point, size, value, unit) and REPORT.txt."""
import os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor

H = os.path.expanduser('~/loom-experiments')
E = '/scratch/harshanavkis/loom-proj/e8-astrasim'
REPO = '/scratch/harshanavkis/loom-proj/astra-sim-fresh'
N3 = f'{REPO}/extern/network_backend/ns-3'
ASTRA = f'{N3}/build/scratch/ns3.42-AstraSimNetwork-default'
REPLAY = f'{H}/val_model/bin/proto-replay'

# refuse a binary not built from the current model sources (2026-10-20 stale-binary pilot)
for _b in (ASTRA, REPLAY):
    _r = subprocess.run(['/scratch/harshanavkis/loom-proj/e8-astrasim/tools/check_ns3_build.sh', _b], capture_output=True, text=True)
    print(_r.stdout.strip())
    if _r.returncode:
        sys.exit(_r.stdout + _r.stderr)
POINTS = (('100', 100, 57.6), ('200', 200, 57.6), ('400', 400, 57.6), ('800', 800, 115.2), ('1600', 1600, 230.4),
          ('800gen5', 800, 57.6))
LAT = (0, 64, 256, 1024, 4096, 16384, 65536)
STREAM = (4096, 65536, 1 << 20)


def config(out, name, sysname, gbps, pcie, topo, gps):
    lines = []
    for l in open(f'{E}/e8/clusters/n16/{sysname}.txt'):
        k = l.split()[0] if l.split() else ''
        if k in ('TOPOLOGY_FILE', 'PCIE_LINK_GBPS', 'GPUS_PER_SERVER'):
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
           f'--logical-topology-configuration={E}/e8/clusters/n16/logical.json', '--comm-group-configuration=empty']
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=f'{N3}/build/scratch', timeout=21600)
    open(log, 'w').write(r.stdout + r.stderr)
    fin = [int(m[1]) for m in re.finditer(r'loom_rank \d+ .* finished_ns (\d+)', r.stdout + r.stderr)]
    return max(fin) / 1e3 if len(fin) == 16 else None


def main():
    out = sys.argv[1] if len(sys.argv) > 1 else f'{H}/val_model/sweep/{time.strftime("%Y%m%d_%H%M")}'
    os.makedirs(f'{out}/runs', exist_ok=True)
    jobs = {}
    with ThreadPoolExecutor(16) as ex:
        for tag, gbps, pcie in POINTS:
            t2 = f'{out}/topo2_{tag}.txt'
            open(t2, 'w').write(f'3 1 2\n2\n0 2 {gbps}Gbps 0.000155ms 0\n1 2 {gbps}Gbps 0.000155ms 0\n')
            t16 = f'{out}/topo16_{tag}.txt'
            open(t16, 'w').write(open(f'{E}/e8/clusters/n16/topo.txt').read().replace('400Gbps', f'{gbps}Gbps'))
            for sy in ('rdma', 'loom'):
                c2 = config(out, f'p2p_{sy}_{tag}', sy, gbps, pcie, t2, 1)
                c16 = config(out, f'a2a_{sy}_{tag}', sy, gbps, pcie, t16, 8)
                for s in LAT:
                    jobs[('lat', sy, tag, s)] = ex.submit(replay, c2, [fl(0, 0, 1, 1 if s else 0, s)], out, f'lat_{sy}_{tag}_{s}')
                for s in STREAM:
                    n = min((64 << 20) // s, 1024)
                    jobs[('stream', sy, tag, s)] = ex.submit(replay, c2, [fl(0, 0, 1, n, s), fl(1, 1, 0, 0, 0, 'after 0')],
                                                             out, f'stream_{sy}_{tag}_{s}')
                jobs[('a2a', sy, tag, 16384)] = ex.submit(a2a, c16, out, f'a2a_{sy}_{tag}')
        res = {k: j.result() for k, j in jobs.items()}
    rows, rep = ['exp\tsystem\tpoint\tsize\tvalue\tunit'], []
    for tag, gbps, pcie in POINTS:
        rep.append(f'\n{tag} Gbps, PCIe {pcie} GB/s (model)')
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
        sys.exit('run_sweep.py is retired (hand-written replayer): use run_sweep_astra.py, or ALLOW_REPLAYER=1 to rerun it')
    main()
