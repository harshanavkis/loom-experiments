#!/usr/bin/env bash
# 2026-10-27 night (owner: "when the hardware is ready, try it out"): window-32 images (Coyote window32 cd18fd94).
#   A. perf_rdma-w32: QP curve amy<->rose (run_qpcurve_20261027.sh: rdma_mqp --flag-in-data, 1-4 QPs, both ways vs one
#      way, 5 rounds, nstats per point) and 16 MiB both ways (run_bidir2way_20261027.sh), as the 10-27 window-16 runs.
#   B. loom-switch-w32: U280-only regression vs build 3 (regress/20261026_loom-switch-reads3_r3).
# Each stage waits for its staged image. Log: night_w32_20261027.log. Stages print STAGE_A_DONE / STAGE_B_DONE.
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
RI=$B/perf_rdma-w32/hw/bitstreams/cyt_top.bit; LI=$B/loom-switch-w32/hw/bitstreams/cyt_top.bit
wait_img() { while [ ! -f "$1" ]; do grep -q -E 'EXIT [1-9]' $X/wait_$2_w32.log 2>/dev/null && { echo "BUILD $2 FAILED"; return 1; }; sleep 60; done; sleep 30; }
echo "== $(date -u +%H:%M) A: waiting for $RI"
if wait_img $RI rdma; then
    echo "== $(date -u +%H:%M) A1 qpcurve"; RDMA_IMG=$RI bash $X/bidir/run_qpcurve_20261027.sh 2>&1 | tail -n 40
    echo "== $(date -u +%H:%M) A2 bidir2way"; RDMA_IMG=$RI bash $X/bidir/run_bidir2way_20261027.sh 2>&1 | tail -n 25
fi
echo "STAGE_A_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) B: waiting for $LI"
if wait_img $LI switch; then
    OUT=$X/regress/20261028_loom-switch-w32; mkdir -p $OUT
    cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv \
        bash examples/loom_switch/regress.sh $OUT --setup $LI none 2>&1 | tail -n 60
fi
echo "STAGE_B_DONE $(date -u +%H:%M)"
