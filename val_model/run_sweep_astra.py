#!/usr/bin/env python3
"""Fig 11 (sensitivity) through ASTRA-sim (2026-10-27, owner: every model number through Chakra + AstraSim_Analytical_Loom,
never a hand-written replayer; was run_sweep_an.py with an_replay for the one-message points). Same configs, points and
all-to-all as run_sweep_an.py (imported, unchanged); only the one-message latency changes: a Chakra trace of one message
from GPU 0 to GPU 1 (tools/gen_p2p.py --pre NS: the GPU's work per message first, RDMA's post call 2,560 ns, Loom's stores
710 ns, x k at the gpuw<k> points for RDMA; RDMA's staging copy is the configs' STAGE_COPY, applied by the frontend), run
with a roofline system file at 1 op per ns and ASTRA_CONCURRENT_SENDS=1; latency = GPU 1's finish (the message seen).
Points and sizes = those Fig 11 plots: link rate 100 .. 1600 Gbps, pcie<k>, gpuw<k>, pipe<k>; 64 B .. 64 KiB.
  python3 -I run_sweep_astra.py [out dir]      (in the e8 nix shell)
Writes <out>/sweep.tsv (as run_sweep_an.py: exp, system, point, size, value, unit) and REPORT.txt (with an_replay's values
from CMP = sweep_an/20261026_nostagens, the data of the current Fig 11, next to them)."""
import json, os, re, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_sweep_an as S

E, REPO, ASTRA, H = S.E, S.REPO, S.ASTRA, S.H
MEM = f'{REPO}/examples/remote_memory/analytical/no_memory_expansion.json'
CMP = os.environ.get('CMP', f'{H}/val_model/sweep_an/20261026_nostagens/sweep.tsv')
SIZES = (64, 4096, 16384, 65536)
TAGS = ('100', '200', '400', '800', '1600') + tuple(f'pcie{k:g}' for k in S.PCIE_SCALES) + \
       tuple(f'gpuw{k:g}' for k in S.GPUW_SCALES) + tuple(f'pipe{k:g}' for k in S.PIPE_SCALES)
SYSCFG = {'scheduling-policy': 'FIFO', 'endpoint-delay': 0, 'active-chunks-per-dimension': 1, 'preferred-dataset-splits': 1,
          'collective-optimization': 'localBWAware', 'local-mem-bw': 4800, 'boost-mode': 0,
          'all-reduce-implementation': ['direct'], 'all-gather-implementation': ['direct'],
          'reduce-scatter-implementation': ['direct'], 'all-to-all-implementation': ['direct'],
          'roofline-enabled': 1, 'peak-perf': 0.001}   # compute nodes: num_ops = ns


def gen_p2p(out, size, pre):
    a = [sys.executable, '-I', f'{E}/tools/gen_p2p.py', out, str(size), '1'] + (['--pre', str(pre)] if pre else [])
    subprocess.run(a, check=True, capture_output=True)


def lat(cfg, sysj, wl, log):   # -> GPU 1's finish (us)
    args = [ASTRA, f'--workload-configuration={wl}', f'--system-configuration={sysj}',
            f'--remote-memory-configuration={MEM}', f'--network-configuration={cfg}']
    r = subprocess.run(args, capture_output=True, text=True, env=dict(os.environ, ASTRA_CONCURRENT_SENDS='1'))
    open(log, 'w').write(' '.join(args) + '\n' + r.stdout + r.stderr)
    fin = {int(m[1]): int(m[2]) for m in re.finditer(r'^loom_rank (\d+) .* finished_ns (\d+)', r.stdout, re.M)}
    if r.returncode or 1 not in fin:
        raise RuntimeError(f'exit {r.returncode}: {log}')
    return fin[1] / 1e3


def main():
    out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else f'{H}/val_model/sweep_astra/{time.strftime("%Y%m%d_%H%M")}')
    os.makedirs(f'{out}/runs', exist_ok=True)
    sysj = f'{out}/system_roofline.json'
    json.dump(SYSCFG, open(sysj, 'w'), indent=1)
    pts = {t: (g, p, ov) for t, g, p, ov in S.POINTS}
    jobs = {}
    with ThreadPoolExecutor(32) as ex:
        for tag in TAGS:
            gbps, pcie, ov = pts[tag]
            t2 = f'{out}/topo2_{tag}.txt'
            open(t2, 'w').write(f'3 1 2\n2\n0 2 {gbps}Gbps 0.000155ms 0\n1 2 {gbps}Gbps 0.000155ms 0\n')
            t16 = f'{out}/topo16_{tag}.txt'
            open(t16, 'w').write(open(f'{E}/e8/clusters/n16/topo.txt').read().replace('400Gbps', f'{gbps}Gbps'))
            for sy in ('rdma', 'loom'):
                c2 = S.config(out, f'p2p_{sy}_{tag}', sy, gbps, pcie, t2, 1, ov(sy))
                c16 = S.config(out, f'a2a_{sy}_{tag}', sy, gbps, pcie, t16, 8, ov(sy))
                pre = round(S.GPU_POST_NS[sy] * S.gpu_scale(tag, sy))
                for s in SIZES:
                    wl = f'{out}/wl/lat_{sy}_{tag}_{s}'
                    gen_p2p(wl, s, pre)
                    jobs[('lat', sy, tag, s)] = ex.submit(lat, c2, sysj, f'{wl}/p2p', f'{out}/runs/lat_{sy}_{tag}_{s}.log')
                jobs[('a2a', sy, tag, 16384)] = ex.submit(S.a2a, c16, out, f'a2a_{sy}_{tag}')
        res = {k: j.result() for k, j in jobs.items()}
    old = {}
    if os.path.exists(CMP):
        for l in open(CMP).read().splitlines()[1:]:
            e, sy, pt, sz, v, _ = l.split('\t')
            old[(e, sy, pt, int(sz))] = float(v)
    rows = ['exp\tsystem\tpoint\tsize\tvalue\tunit']
    rep = [f'# run_sweep_astra.py {out} (model); an_replay = {CMP}',
           f'# binary {S.md5(ASTRA) if hasattr(S, "md5") else ""}']
    for tag in TAGS:
        rep.append(f'\n{tag}:')
        for s in SIZES:
            v = {sy: res[('lat', sy, tag, s)] for sy in ('rdma', 'loom')}
            rows += [f'lat\t{sy}\t{tag}\t{s}\t{v[sy]:.3f}\tus' for sy in v]
            o = {sy: old.get(('lat', sy, tag, s)) for sy in v}
            cmp = (f' | an_replay RDMA {o["rdma"]:.2f} Loom {o["loom"]:.2f} RDMA/Loom {o["rdma"] / o["loom"]:.2f}'
                   if all(o.values()) else '')
            rep.append(f'  latency {s:>6} B: RDMA {v["rdma"]:7.2f} Loom {v["loom"]:7.2f} us  RDMA/Loom {v["rdma"] / v["loom"]:.2f}{cmp}')
        v = {sy: res[('a2a', sy, tag, 16384)] for sy in ('rdma', 'loom')}
        rows += [f'a2a\t{sy}\t{tag}\t16384\t{v[sy]:.3f}\tus' for sy in v if v[sy]]
        o = {sy: old.get(('a2a', sy, tag, 16384)) for sy in v}
        if all(v.values()):
            rep.append(f'  all-to-all 16 GPUs 16 KiB: RDMA {v["rdma"]:.2f} Loom {v["loom"]:.2f} us  RDMA/Loom {v["rdma"] / v["loom"]:.2f}'
                       + (f' | before RDMA {o["rdma"]:.2f} Loom {o["loom"]:.2f}' if all(o.values()) else ''))
    open(f'{out}/sweep.tsv', 'w').write('\n'.join(rows) + '\n')
    open(f'{out}/REPORT.txt', 'w').write('\n'.join(rep) + '\n')
    print('\n'.join(rep))


if __name__ == '__main__':
    main()
