#!/usr/bin/env python3
"""Fig 9 PREVIEW (2026-10-27 evening, owner: "what if we show bar plots instead?", then "loom is one everywhere?": one bar per
size = RDMA / Loom MEASURED, every size; triangle = RDMA's MODEL over Loom's measured time, diamond on the 1x line = Loom's
MODEL over its measured time). Was: per collective and rank count, grouped
bars at 4 sizes, every value over Loom's MEASURED time at that point (Loom's bar = 1, RDMA's bar = RDMA / Loom); hollow
markers = each system's MODEL time on the same scale (its own model error is the marker's distance from its bar top).
  Loom, RDMA registered  MEASURED (as plot_coll_stage.py / plot_coll_abs.py)
  Loom, RDMA             MODEL     ~/loom-experiments/val_model/runs_astra/current/compare.tsv (run_val_astra.py)
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I plot_coll_bars.py <out dir>" """
import os, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, '/scratch/harshanavkis/loom-proj/e8-astrasim/tools')
os.chdir(HERE)
import plot_coll_stage as P
import plot_coll_ratio as R
import plot_strips as ps
import matplotlib.pyplot as plt
import matplotlib.ticker as mticker
from matplotlib.lines import Line2D
from matplotlib.patches import Patch

SIZES = P.SIZES


def main(out):
    os.makedirs(out, exist_ok=True)
    h = 0.34 + 0.43 + (2 + 0.15) * ps.PANEL_H
    fig, axes = plt.subplots(2, 5, figsize=(ps.W, h), sharey=True)
    fig.subplots_adjust(left=0.085, right=0.995, top=1 - 0.34 / h, bottom=0.43 / h, wspace=0.12, hspace=0.15)
    M = R.model()
    w = 0.62
    for row, n in enumerate((2, 3)):
        for col, (c, name) in enumerate(P.COLLS):
            ax = axes[row][col]
            for i, s in enumerate(SIZES):
                lm = P.med(P.SESS[n], P.loom_v(n, c), c, s)
                rm = P.med(P.SESS[n], P.REG_V[n], c, s)
                ax.bar(i, rm / lm, w, color=ps.RDMA, edgecolor='k', linewidth=0.4, zorder=2)
                for sy, mk, fc in (('rdma', '^', 'white'), ('loom', 'D', ps.LOOM)):
                    mo = M.get((n, sy, c, s))
                    if mo:
                        ax.plot(i, mo / lm, marker=mk, color=fc, markeredgecolor='k', markersize=3.6,
                                markeredgewidth=0.8, zorder=4, linestyle='none')
            ax.axhline(1.0, color='k', linewidth=0.5, zorder=3)
            ax.set_ylim(0, 1.9)
            ps.finish(ax)
            ps.size_ticks(ax, SIZES)
            ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: f'{v:g}×'))
            if row == 0:
                ax.set_xticklabels([])
                ax.set_title(name, fontsize=ps.FONT['title'], color='navy', fontweight='bold', pad=2.5)
            if col == 0:
                ax.set_ylabel(f'{n} ranks\nRDMA / Loom', fontsize=ps.FONT['label'])
    fig.text(0.53, 0.015, 'Data per rank', ha='center', fontsize=ps.FONT['label'])
    hd = [Patch(facecolor=ps.RDMA, edgecolor='k', linewidth=0.4),
          Line2D([0], [0], marker='^', color='white', markeredgecolor='k', markersize=3.6, markeredgewidth=0.8, linestyle='none'),
          Line2D([0], [0], marker='D', color=ps.LOOM, markeredgecolor='k', markersize=3.6, markeredgewidth=0.8, linestyle='none')]
    lab = ['RDMA / Loom (measured)', 'RDMA (model) / Loom', 'Loom (model) / Loom']
    fig.legend(hd, lab, loc='upper center', bbox_to_anchor=(0.53, 1.0), ncol=3, frameon=False, fontsize=ps.FONT['legend'],
               columnspacing=1.2, handletextpad=0.4)
    ps.save(fig, out, 'coll-bars')


if __name__ == '__main__':
    main(sys.argv[1])
