#!/usr/bin/env bash
# 2026-11-11 COPY of run_val_icrc_new_20261028.sh for the pre-submission rerun: every input from the f6m rerun dirs; PT_NS = new reads 256 B PTDMA - loads = 8.09 - 7.31 us = 0.78 (computed). NOT RUN until the store-time A/B decides the stages.
# 2026-11-12: STAGES = amy-sender breakdown (owner chose amy; rose stores 370 ns), E5PRE = the two-rank Fig 9 symlink dir (median starts at 1-16 MiB rs / ar_ring), REDSHIFT = redmix_f6m2 (Loom reductions from the same runs).
# 2026-10-28 night (owner: "redo the model validation" on the new 2-rank data): new images' E1/E2/E4 (D124_DIR), 8 B stages
# (STAGES_TSV), copy engine 0.82 us (PT_NS: 256 B PTDMA 8.12 - load 7.30, e2/20261028_2237_reads), 2-rank collectives RDMA
# 0340_coll2f + Loom 1737_lstep (ag/a2a/bc) + Loom 2318_redloom (rs/ar_ring; listed LAST = wins), reductions redmix3 (max
# over ranks), ideal link 12.00 GB/s. Output runs_astra/20261112_f6m.
cd /home/harshanavkis/loom-experiments/val_model
exec nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "D124_DIR=/home/harshanavkis/loom-experiments/e5_ptdma/20261111_1933_fig9s_f6m STAGES_TSV=/home/harshanavkis/loom-experiments/e2/20261112_0527_breakdown_amysender/stages.tsv PT_NS=780 E5PRE='2:/home/harshanavkis/loom-experiments/e5_ptdma/20261112_fig9_2r_f6m' IDEAL_LINK=1 IDEAL_GBS=12.00 REDSHIFT=/home/harshanavkis/loom-experiments/e5_ptdma/20261112_redmix_f6m2 REDSHIFT_RATE=0 REDSHIFT_AGG=max python3 run_val_astra.py /home/harshanavkis/loom-experiments/val_model/runs_astra/20261112_f6m"
