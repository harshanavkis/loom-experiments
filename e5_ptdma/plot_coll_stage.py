#!/usr/bin/env python3
"""PREVIEW (2026-10-25, owner: plot the 2- and 3-rank data for all sizes; then: absolute times in us, not ratios): the
prototype's collectives, time per collective (log scale) per data size, one row per rank count (2, 3), one panel per collective (ag, a2a, rs, ar_ring, bc).
  RDMA registered   MEASURED  rdma_coll_e5 / rdma_colln --host --acked (posts from the registered buffer)
  RDMA staged (CPU) MEASURED  the same with --stage (memcpy into a registered send buffer, 512 KiB pieces, sfence, post)
  RDMA staged (GPU) COMPUTED  registered + the model's staging cost (350 ns + bytes at 2.4 TB/s per put, 512 KiB pieces)
Loom = ce_coll / ce_colln PTDMA, acked. Medians over 10 timed runs (table.py).
Both rows (10-25): the same binaries, images (loom-switch-stamp, perf_rdma-stamp-noila) and protocol: the flag in the last
  8 B of each data block, both systems (Loom ce_colln ptdmaackedfid; RDMA rdma_colln hoststepf / hoststagedstepf = --acked-step
  --cmd-guard 16 --flag-in-data [--stage]); a separate 64 B signal packet behind another packet is dropped by the RoCE stack's
  icrc.sv (Coyote bug, 2026-10-25). 2 ranks = 20261025_1806_coll2f (run_coll2fid_20261025.sh), 3 ranks = 20261025_1451_coll3.
  (The 10-24 2-rank row, separate 8 B signals: 20261024_0815_e5stage + 20261024_1543_e5stage, useracked / hostacked.)
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I plot_coll_stage.py <out dir>" """
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, '/scratch/harshanavkis/loom-proj/e8-astrasim/tools')
os.chdir(HERE)
import table as T
import plot_strips as ps
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
from matplotlib.lines import Line2D

# 2026-10-25 night (owner: RDMA and Loom must do the same things): Loom rerun with its sends waited for once per step, as
# RDMA (ce_colln --acked-step --flag-in-data; was --acked = after every push), bc's ack = an 8 B CPU store (--ack-store);
# 20261025_2152_lstep (run_lstep_20261025.sh). RDMA unchanged (first match wins: Loom names exist only in 20261025_2152_lstep).
SESS = {2: ['20261025_2152_lstep', '20261025_1806_coll2f'],
        3: ['20261025_2152_lstep', '20261025_1451_coll3']}
LOOM_V = {2: 'stepfid_2', 3: 'stepfid_3'}   # was ptdmaackedfid (20261025_1806_coll2f / 20261025_1451_coll3)
LOOM_V_BC = {2: 'stepfidst_2', 3: 'stepfidst_3'}


def loom_v(n, c):
    return LOOM_V_BC[n] if c == 'bc' else LOOM_V[n]
REG_V = {2: 'hoststepf', 3: 'hoststepf'}
STG_V = {2: 'hoststagedstepf', 3: 'hoststagedstepf'}
COLLS = (('ag', 'all-gather'), ('a2a', 'all-to-all'), ('rs', 'reduce-scatter'), ('ar_ring', 'all-reduce (ring)'),
         ('bc', 'broadcast'))
SIZES = T.SIZES
GB, NS, CH = 2.4e6, 0.0, 512 * 1024   # model STAGE_COPY: B/us, us per put (none since 2026-10-26, was 0.350), piece


def put(prev, b):
    return NS + (prev + min(b, CH)) / GB


def gpu_add(n, c, S):   # computed staging on the critical path per collective (us), as stage_table.py
    if n == 2:
        return {'ag': put(0, S), 'a2a': put(0, S / 2), 'rs': put(0, S / 2), 'ar_ring': 2 * put(0, S / 2), 'bc': put(0, S)}[c]
    C = S / 3
    return {'ag': put(S, S), 'a2a': put(C, C), 'rs': put(C, C), 'ar_ring': 4 * put(0, C), 'bc': put(S, S)}[c]


def med(ds, v, c, s):
    x = T.first_runs(ds, v, c, s)
    return T.median_ci(x)[0] if x else None


def main(out):
    os.makedirs(out, exist_ok=True)
    fig, axes = plt.subplots(2, 5, figsize=(ps.W, 3.05), sharey='row')
    fig.subplots_adjust(left=0.085, right=0.995, top=0.84, bottom=0.17, wspace=0.12, hspace=0.42)
    xs = list(range(len(SIZES)))
    for row, n in enumerate((2, 3)):
        for col, (c, name) in enumerate(COLLS):
            ax = axes[row][col]
            loom = {s: med(SESS[n], loom_v(n, c), c, s) for s in SIZES}
            reg = {s: med(SESS[n], REG_V[n], c, s) for s in SIZES}
            stg = {s: med(SESS[n], STG_V[n], c, s) for s in SIZES}
            r = lambda d, s: d[s] if d.get(s) else float('nan')
            ax.plot(xs, [r(loom, s) for s in SIZES], color=ps.LOOM, marker='D', **ps.LN)
            ax.plot(xs, [r(reg, s) for s in SIZES], color=ps.RDMA, marker='^', **ps.LN)
            ax.plot(xs, [r(stg, s) for s in SIZES], color=ps.RDMA, marker='s', linestyle='--', **ps.LN)
            gpu = {s: reg[s] + gpu_add(n, c, s) for s in SIZES if reg.get(s)}
            ax.plot(xs, [r(gpu, s) for s in SIZES], color='0.35', marker='o', **ps.MODEL_LN)
            ax.set_yscale('log')
            ps.finish(ax)
            ps.size_ticks(ax, SIZES)
            if row == 0:
                ax.set_xticklabels([])
                ax.set_title(name, fontsize=ps.FONT['title'], color='navy', fontweight='bold', pad=2.5)
            if col == 0:
                ax.set_ylabel(f'{n} ranks\nTime [µs]', fontsize=ps.FONT['label'])
    fig.text(0.53, 0.015, 'Data per rank', ha='center', fontsize=ps.FONT['label'])
    h = [Line2D([0], [0], color=ps.LOOM, marker='D', **ps.LN), Line2D([0], [0], color=ps.RDMA, marker='^', **ps.LN),
         Line2D([0], [0], color=ps.RDMA, marker='s', linestyle='--', **ps.LN),
         Line2D([0], [0], color='0.35', marker='o', **ps.MODEL_LN)]
    lab = ['Loom', 'RDMA, registered buffer', 'RDMA, staged by the CPU', 'RDMA, staged by a GPU (computed)']
    fig.legend(h, lab, loc='upper center', bbox_to_anchor=(0.53, 1.0), ncol=4, frameon=False, fontsize=ps.FONT['legend'],
               columnspacing=1.2, handletextpad=0.4)
    ps.save(fig, out, 'coll-stage')


if __name__ == '__main__':
    main(sys.argv[1])
