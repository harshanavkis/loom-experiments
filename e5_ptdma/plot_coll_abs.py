#!/usr/bin/env python3
"""Fig 9 (2026-10-27 evening, owner: "wouldn't absolute times be better? we can remove the rdma staged by CPU"): the
prototype's collectives as time per collective (log axis) per collective and size, one row per rank count (2, 3), so that the
model's match shows per system:
  Loom             MEASURED  (as plot_coll_stage.py: e5_ptdma/20261025_2152_lstep, flag in the data, waits once per step)
  RDMA registered  MEASURED  (20261025_1806_coll2f / 20261025_1451_coll3, hoststepf)
  Loom, RDMA       MODEL     dotted, hollow markers: ~/loom-experiments/val_model/runs_astra/current/compare.tsv
                             (run_val_astra.py: ASTRA-sim, the tools' steps as Chakra point-to-point nodes, every input measured)
RDMA staged by the CPU is dropped (owner). The ratio version of the same data: plot_coll_ratio.py.
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I plot_coll_abs.py <out dir>" """
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, '/scratch/harshanavkis/loom-proj/e8-astrasim/tools')
os.chdir(HERE)
import plot_coll_stage as P
import plot_coll_ratio as R
import plot_strips as ps
import matplotlib.pyplot as plt
from matplotlib.lines import Line2D


def main(out):
    os.makedirs(out, exist_ok=True)
    h = 0.34 + 0.43 + (2 + 0.15) * ps.PANEL_H   # as plot_coll_ratio.py
    fig, axes = plt.subplots(2, 5, figsize=(ps.W, h), sharey='row')
    fig.subplots_adjust(left=0.085, right=0.995, top=1 - 0.34 / h, bottom=0.43 / h, wspace=0.12, hspace=0.15)
    xs = list(range(len(P.SIZES)))
    M = R.model()
    nan = float('nan')
    for row, n in enumerate((2, 3)):
        for col, (c, name) in enumerate(P.COLLS):
            ax = axes[row][col]
            loom = {s: P.med(P.SESS[n], P.loom_v(n, c), c, s) for s in P.SIZES}
            reg = {s: P.med(P.SESS[n], P.REG_V[n], c, s) for s in P.SIZES}
            for d, sy, color, mk in ((loom, 'loom', ps.LOOM, 'D'), (reg, 'rdma', ps.RDMA, '^')):
                ax.plot(xs, [d[s] if d.get(s) else nan for s in P.SIZES], color=color, marker=mk, **ps.LN)
                ax.plot(xs, [M.get((n, sy, c, s), nan) for s in P.SIZES], color=color, marker=mk, markeredgecolor=color,
                        **ps.MODEL_LN)
            ax.set_yscale('log')
            ps.finish(ax)
            ps.size_ticks(ax, P.SIZES)
            if row == 0:
                ax.set_xticklabels([])
                ax.set_title(name, fontsize=ps.FONT['title'], color='navy', fontweight='bold', pad=2.5)
            if col == 0:
                ax.set_ylabel(f'{n} ranks\nTime [µs]', fontsize=ps.FONT['label'])
    fig.text(0.53, 0.015, 'Data per rank', ha='center', fontsize=ps.FONT['label'])
    g = '0.25'
    hd = [Line2D([0], [0], color=ps.RDMA, linewidth=1.6), Line2D([0], [0], color=ps.LOOM, linewidth=1.6),
          Line2D([0], [0], color=g, marker='o', **{**ps.LN, 'markerfacecolor': g}),
          Line2D([0], [0], color=g, marker='o', markeredgecolor=g, **ps.MODEL_LN)]
    lab = ['RDMA', 'Loom', 'measured', 'model']
    fig.legend(hd, lab, loc='upper center', bbox_to_anchor=(0.53, 1.0), ncol=4, frameon=False, fontsize=ps.FONT['legend'],
               columnspacing=1.2, handletextpad=0.4)
    ps.save(fig, out, 'coll-abs')


if __name__ == '__main__':
    main(sys.argv[1])
