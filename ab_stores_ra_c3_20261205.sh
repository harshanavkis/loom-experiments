#!/usr/bin/env bash
# 2026-12-05: CPU-store latency at 1 KiB was 4380 ns (Nov, f6m) -> 4734 ns (c3). A/B the same day: the Fig 8a/8b
# script's Loom part (E2 stores + PTDMA, E1, E4) on loom-switch-ra (old static, same RTL otherwise) and loom-switch-c3,
# twice each, alternating. Hosts claimed here (NO_HOG exists).
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
source /scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/hosthog_loom.sh
hog_claim 90 amy rose || { echo "AB FAILED: hosthog"; exit 1; }
for i in 1 2; do for img in ra c3; do
    echo "== $(date -u +%T) $img run $i"
    env LOOM_IMG=$B/loom-switch-$img/hw/bitstreams/cyt_top.bit PARTS=loom TAG=ab_${img}_$i bash $X/e5_ptdma/run_fig9stage_20261028.sh > $X/e5_ptdma/run_fig9s_ab_${img}_$i.log 2>&1
    grep -E "^e2_stores_(256|1024|4096):|FIG9S DONE|FAILED" $X/e5_ptdma/run_fig9s_ab_${img}_$i.log | cut -c1-150
done; done
echo "AB DONE $(date -u +%T)"
hog_release
