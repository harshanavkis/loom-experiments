#!/usr/bin/env python3
"""PREVIEW (2026-10-25, owner: "the lines seem very close to each other and this doesn't show the benefits of loom wrt
rdma, is there another way?"): the same data as plot_coll_stage.py (both rows flag in the data, new image pair), drawn as
RDMA's time over Loom's per collective and size (> 1: Loom faster), linear axis, one row per rank count:
  RDMA registered   / Loom   MEASURED / MEASURED (computed ratio)
  RDMA CPU-staged   / Loom   MEASURED / MEASURED
  (2026-10-26, owner: the GPU-staged series, registered + the model's staging cost, COMPUTED, is dropped: with no fixed
  copy latency it lay on the registered one)
  (2026-10-27, owner: model lines as Fig 8 a/b) RDMA registered / Loom   MODEL / MODEL, dotted, hollow markers:
  ~/loom-experiments/val_model/runs_astra/current/compare.tsv (run_val_astra.py: ASTRA-sim; e5 = 2 ranks, e5n3 = 3 ranks)
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I plot_coll_ratio.py <out dir>" """
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, '/scratch/harshanavkis/loom-proj/e8-astrasim/tools')
os.chdir(HERE)
import plot_coll_stage as P
import plot_strips as ps
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
from matplotlib.lines import Line2D

STG = dict(marker='v', linestyle='-.')
VAL = os.path.expanduser('~/loom-experiments/val_model/runs_astra/current/compare.tsv')   # 2026-10-27: ASTRA-sim (run_val_astra.py); was runs_an (an_replay)


def model():   # (ranks, system, coll, size) -> model us
    d = {}
    for l in open(VAL).read().splitlines()[1:]:
        exp, sy, pt, met, _, mo, _ = l.split('\t')
        if exp in ('e5', 'e5n3'):
            c, s = pt.rsplit('_', 1)
            d[(2 if exp == 'e5' else 3, sy, c, int(s))] = float(mo)
    return d


def main(out):
    os.makedirs(out, exist_ok=True)
    # 2026-10-26 (owner: every evaluation plot shorter, consistent): rows as high as the strips' panels (ps.PANEL_H, was
    # 0.84 in at 3.05 in), the same 0.49 in above and 0.52 in below as before
    # later (owner: "reduce vertical spacing between subplots and legends"): 0.34 in above (was 0.49), 0.43 below (was 0.52), rows 0.15 apart (was 0.42)
    h = 0.34 + 0.43 + (2 + 0.15) * ps.PANEL_H
    fig, axes = plt.subplots(2, 5, figsize=(ps.W, h), sharey=True)
    fig.subplots_adjust(left=0.085, right=0.995, top=1 - 0.34 / h, bottom=0.43 / h, wspace=0.12, hspace=0.15)
    xs = list(range(len(P.SIZES)))
    M = model()
    for row, n in enumerate((2, 3)):
        for col, (c, name) in enumerate(P.COLLS):
            ax = axes[row][col]
            loom = {s: P.med(P.SESS[n], P.loom_v(n, c), c, s) for s in P.SIZES}
            reg = {s: P.med(P.SESS[n], P.REG_V[n], c, s) for s in P.SIZES}
            stg = {s: P.med(P.SESS[n], P.STG_V[n], c, s) for s in P.SIZES}
            q = lambda d, s: d[s] / loom[s] if d.get(s) and loom.get(s) else float('nan')
            ax.axhline(1.0, color='k', linewidth=0.6)
            ax.plot(xs, [q(reg, s) for s in P.SIZES], color=ps.RDMA, marker='^', **ps.LN)
            ax.plot(xs, [q(stg, s) for s in P.SIZES], color=ps.RDMA, **STG, **ps.LN)
            mq = lambda s: M[(n, 'rdma', c, s)] / M[(n, 'loom', c, s)] if (n, 'loom', c, s) in M else float('nan')
            ax.plot(xs, [mq(s) for s in P.SIZES], color=ps.RDMA, marker='^', markeredgecolor=ps.RDMA, **ps.MODEL_LN)
            ax.set_ylim(0.8, 2.6)
            ps.finish(ax)
            ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: f'{v:g}×'))
            ps.size_ticks(ax, P.SIZES)
            if row == 0:
                ax.set_xticklabels([])
                ax.set_title(name, fontsize=ps.FONT['title'], color='navy', fontweight='bold', pad=2.5)
            if col == 0:
                ax.set_ylabel(f'{n} ranks\nRDMA / Loom',   # owner 2026-10-26: no "time"
                               fontsize=ps.FONT['label'])
    fig.text(0.53, 0.015, 'Data per rank', ha='center', fontsize=ps.FONT['label'])
    h = [Line2D([0], [0], color=ps.RDMA, marker='^', **ps.LN), Line2D([0], [0], color=ps.RDMA, **STG, **ps.LN),
         Line2D([0], [0], color=ps.RDMA, marker='^', markeredgecolor=ps.RDMA, **ps.MODEL_LN)]
    lab = ['RDMA, registered buffer', 'RDMA, staged by the CPU', 'model, registered buffer']
    fig.legend(h, lab, loc='upper center', bbox_to_anchor=(0.53, 1.0), ncol=3, frameon=False, fontsize=ps.FONT['legend'],
               columnspacing=1.2, handletextpad=0.4)
    ps.save(fig, out, 'coll-ratio')


if __name__ == '__main__':
    main(sys.argv[1])
