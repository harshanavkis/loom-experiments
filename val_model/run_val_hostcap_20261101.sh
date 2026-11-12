#!/usr/bin/env bash
# 2026-11-01 (owner: "model clara's cap"): as run_val_icrc_new_20261028.sh + HOSTCAP3 = clara's (host 2) measured both-ways send rate on its link in the 3-rank two-way collectives (Loom 10.18, RDMA 10.08 GB/s; bidir/20261101_0058_lpairbw, _0103_pairbw, _0109_clara). Original header:
# 2026-10-28 night (owner: "redo the model validation" on the new 2-rank data): new images' E1/E2/E4 (D124_DIR), 8 B stages
# (STAGES_TSV), copy engine 0.82 us (PT_NS: 256 B PTDMA 8.12 - load 7.30, e2/20261028_2237_reads), 2-rank collectives RDMA
# 0340_coll2f + Loom 1737_lstep (ag/a2a/bc) + Loom 2318_redloom (rs/ar_ring; listed LAST = wins), reductions redmix3 (max
# over ranks), ideal link 12.00 GB/s. Output runs_astra/20261028_icrc_new.
cd /home/harshanavkis/loom-experiments/val_model
exec nix-shell /scratch/harshanavkis/loom-proj/e8-astrasim/shell.nix --run "D124_DIR=/home/harshanavkis/loom-experiments/e5_ptdma/20261028_2257_fig9s_icrc STAGES_TSV=/home/harshanavkis/loom-experiments/e2/20261028_2310_breakdown/stages.tsv PT_NS=820 E5PRE='2:/home/harshanavkis/loom-experiments/e5_ptdma/20261028_0340_coll2f,2:/home/harshanavkis/loom-experiments/e5_ptdma/20261028_1737_lstep,2:/home/harshanavkis/loom-experiments/e5_ptdma/20261028_2318_redloom' HOSTCAP3=loom:2:10.18,rdma:2:10.08 IDEAL_LINK=1 IDEAL_GBS=12.00 REDSHIFT=/home/harshanavkis/loom-experiments/e5_ptdma/20261028_redmix3 REDSHIFT_RATE=0 REDSHIFT_AGG=max python3 run_val_astra.py /home/harshanavkis/loom-experiments/val_model/runs_astra/20261101_hostcap"
