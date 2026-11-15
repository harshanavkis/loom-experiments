#!/usr/bin/env python3
"""Fig 9 PREVIEW (2026-10-27 evening, owner: "what if we keep absolute values but on log scales?"): per collective and rank
count, grouped bars at every size, each system's MEASURED time per collective (us, log axis), Loom and RDMA side by side; a
hollow marker on each bar = that system's MODEL time (diamond Loom, triangle RDMA).
  Loom, RDMA registered  MEASURED (as plot_coll_stage.py / plot_coll_abs.py)
  Loom, RDMA             MODEL     ~/loom-experiments/val_model/runs_astra/current/compare.tsv (run_val_astra.py)
  nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "python3 -I plot_coll_absbars.py <out dir>"
2026-10-27 night (owner chose this form from four variants: "i like the error strips, but you can remove the markers? and
maybe on the loom or rdma bar say how much speedup or slowdown"): no model markers; above each pair RDMA's measured time over
Loom's (red: Loom faster, black: equal at 2 digits, grey: Loom slower); under each rank row a strip with each system's model
error (model - measured) / measured in %, + = model slower. Was markers on the bars: plot_coll_absbars.py.pre_errstrip_20261027.
2026-10-28 (owner: the errors are small -> no error strips, model errors in the text): bars + labels only; 2 ranks = the
window-32 hardware (Loom loom-switch-icrc: rs / ar_ring 20261028_1756_redloom (in-place reductions, the model's inputs), the
rest 20261028_1737_lstep; RDMA perf_rdma-w32 20261028_0340_coll2f); 3 ranks unchanged (10-25, window 16). Was the strips
version: plot_coll_absbars.py.pre_nostrip_20261028."""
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

BOTTOM = 1.0   # us, the bars' base on the log axis
# 2026-11-10 (owner: "reduce the height of plots in figure 9? same with its legend"): Fig 9's own panel height (was
# plot_strips PANEL_H = 0.58 in, shared with Figs 8/10/11), legend 7 -> 6 pt, log axis top 5e5 -> YMAX so the 7 pt ratio
# labels stay inside the shorter panels. Backup plot_coll_absbars.py.pre_short3_20261110.
PANEL9 = float(os.environ.get('PANEL9', 0.48))
YMAX = float(os.environ.get('YMAX9', 3e6))
# 2026-11-15 (owner: legends must match Fig 8's 5 pt in all plots): 6.0 -> 5.0
LEG9 = float(os.environ.get('LEG9', 5.0))
# 2026-11-10 (owner: "use the same color scheme? think figure 9 has different colors compared to rest"): bars as Fig 10's
# (plot_strips strip_b / panel_moe: the system color at alpha 0.55, black 0.4 pt edges; was full color, 0.3 pt edges)
BAR_A = float(os.environ.get('BAR_A9', 0.55))
BOT9 = float(os.environ.get('BOT9', 0.38))   # 2026-11-10 (owner: "reduce the gap between 'Data per rank' and the x axis"): was 0.30 in
# 2026-11-12 (pre-submission rerun on the f6m images, owner: "just update the paper"): two ranks = the symlink dir built by
# make_fig9_2r_f6m_20261112.py (tonight's complete runs; rs / ar_ring 1-16 MiB = the median of 5 program starts per system);
# three ranks = the f6m rerun. The previous figure: SESS2=20261028_2318_redloom,20261028_1737_lstep,20261028_0340_coll2f
# SESS3=20261031_2332_l3w32,20261031_1824_coll3 VAL9=<runs_astra>/20261028_icrc_new/compare.tsv (backup .pre_rerun_20261112).
P.SESS[2] = os.environ.get('SESS2', '20261112_fig9_2r_f6m').split(',')   # first match wins
# 2026-11-03 (owner: "don't all the runs use 32 sized window? then why not keep it consistent?"): 3 ranks = the window-32
# runs on the fixed images (Loom loom-switch-f6m --window 32, same options as the 2-rank row, build_red: 20261031_2332_l3w32;
# RDMA perf_rdma-f6m hoststepf, same rdma_colln: 20261031_1824_coll3). Was the 10-25 window-16 runs
# ['20261025_2152_lstep', '20261025_1451_coll3'] (plot_coll_stage.SESS[3]).
P.SESS[3] = os.environ.get('SESS3', '20261111_2147_l3w32,20261111_2228_coll3').split(',')
# 2026-10-28 night: rs / ar_ring from 20261028_2318_redloom (quiet hosts; was 1756_redloom, amy loaded by another user's jobs)
# 2026-10-28 later (owner: the model is validated at two ranks only -> its error strip under the two-rank row only): model =
# the two-rank validation run (IDEAL_GBS=12.00, same-run reductions, max over ranks), not runs_astra/current.
R.VAL = os.environ.get('VAL9', os.path.expanduser('~/loom-experiments/val_model/runs_astra/20261112_f6m/compare.tsv'))   # 2026-10-28 night (was icrc_redmax)


def bars(ax, n, c, w):
    for i, s in enumerate(P.SIZES):
        lv, rv = P.med(P.SESS[n], P.loom_v(n, c), c, s), P.med(P.SESS[n], P.REG_V[n], c, s)
        ax.bar(i - w / 2, lv - BOTTOM, w, bottom=BOTTOM, color=ps.LOOM, alpha=BAR_A, edgecolor='k', linewidth=0.4, zorder=2)
        ax.bar(i + w / 2, rv - BOTTOM, w, bottom=BOTTOM, color=ps.RDMA, alpha=BAR_A, edgecolor='k', linewidth=0.4, zorder=2)
        r = rv / lv
        # 2026-11-08 (owner: bigger annotations on the bars): 4.6 -> 7 pt (plot_strips FONT['bar'])
        ax.text(i, max(lv, rv) * 1.25, f'{r:.2f}×', rotation=90, ha='center', va='bottom', fontsize=ps.FONT['bar'],
                color='firebrick' if r >= 1.005 else ('k' if r > 0.995 else '#555555'))   # 2026-11-10: red as Fig 10's labels (was #c00000)
    ax.set_yscale('log')
    ax.set_ylim(BOTTOM, YMAX)   # 2026-11-10: was 5e5; room for the labels above 16 MiB (2026-11-08: 6e4 -> 5e5 for the 7 pt labels)
    ps.finish(ax)
    ax.set_yticks([1, 10, 100, 1000, 10000])
    ax.yaxis.set_major_formatter(mticker.FuncFormatter(lambda v, _: f'{v:g}'))
    ax.yaxis.set_minor_formatter(mticker.NullFormatter())
    ps.size_ticks(ax, P.SIZES, rotate=True)   # 2026-11-10 (owner: missing x tick labels): every size, rotated; was step=3 (1 KiB, 64 KiB, 4 MiB, horizontal)


def errors(ax, n, c, w, M):
    for i, s in enumerate(P.SIZES):
        for dx, sy, v, color in ((-w / 2, 'loom', P.med(P.SESS[n], P.loom_v(n, c), c, s), ps.LOOM),
                                 (w / 2, 'rdma', P.med(P.SESS[n], P.REG_V[n], c, s), ps.RDMA)):
            mo = M.get((n, sy, c, s))
            if mo:
                ax.bar(i + dx, 100 * (mo - v) / v, w, color=color, alpha=BAR_A, edgecolor='k', linewidth=0.4, zorder=2)
    ax.axhline(0, color='k', linewidth=0.6)
    ax.set_ylim(-10, 10)
    ax.set_yticks([-10, 0, 10])
    ps.finish(ax)
    ps.size_ticks(ax, P.SIZES, rotate=True)   # 2026-11-10: was step=3


def main(out):
    os.makedirs(out, exist_ok=True)
    rows = (('t', 2), ('e', 2), ('t', 3))
    hr = [1, 0.45, 1]
    # 2026-11-08 (cut pass): bottom 0.43 -> 0.30 in, the tick labels are horizontal now; panels unchanged
    # 2026-11-09 (owner, cut pass: "push the legend for figure 9 into the first subplot"): the top band holds only the
    # panel titles (0.34 -> TOP in); the legend sits in the two-rank all-gather panel's upper-left corner.
    TOP = 0.16
    h = TOP + BOT9 + (sum(hr) + 0.15 * (len(hr) - 1)) * PANEL9   # 2026-11-10: was 0.30 + ... * ps.PANEL_H
    fig, axes = plt.subplots(len(rows), 5, figsize=(ps.W, h), sharey='row', gridspec_kw={'height_ratios': hr})
    fig.subplots_adjust(left=0.085, right=0.995, top=1 - TOP / h, bottom=BOT9 / h, wspace=0.12, hspace=0.15)
    M = R.model()
    w = 0.4
    for r, (kind, n) in enumerate(rows):
        for col, (c, name) in enumerate(P.COLLS):
            ax = axes[r][col]
            bars(ax, n, c, w) if kind == 't' else errors(ax, n, c, w, M)
            if r < len(rows) - 1:
                ax.set_xticklabels([])
            if r == 0:
                ax.set_title(name, fontsize=ps.FONT['title'], color='navy', fontweight='bold', pad=2.5)
            if col == 0:
                ax.set_ylabel(f'{n} ranks\nTime [µs]' if kind == 't' else 'Model\nerr. [%]', fontsize=ps.FONT['label'])
    fig.text(0.53, 0.012 / h, 'Data per rank', ha='center', va='bottom', fontsize=ps.FONT['label'])   # 2026-11-10: was y 0.015, baseline
    # 2026-10-28 (owner): no "(measured)" and no "label: RDMA / Loom" entry (the caption says both)
    hd = [Patch(facecolor=ps.LOOM, alpha=BAR_A, edgecolor='k', linewidth=0.4), Patch(facecolor=ps.RDMA, alpha=BAR_A, edgecolor='k', linewidth=0.4)]
    lab = ['Loom', 'RDMA']
    # 2026-11-09: was fig.legend(hd, lab, loc='upper center', bbox_to_anchor=(0.53, 1.0), ncol=2, frameon=False,
    # fontsize=ps.FONT['legend'], columnspacing=1.2, handletextpad=0.4) in a 0.34 in band above the panels.
    axes[0][0].legend(hd, lab, loc='upper left', ncol=2, frameon=False, fontsize=LEG9, handlelength=1.2, columnspacing=0.8,   # 2026-11-10: was ncol 1, ps.FONT['legend'] (one row clears the ratio labels)
                      handletextpad=0.4, labelspacing=0.15, borderaxespad=0.25)
    ps.save(fig, out, 'coll-absbars')


if __name__ == '__main__':
    main(sys.argv[1])
