#!/usr/bin/env bash
# 2026-10-28 03:15 (night): stage B of night_w32_20261027.sh again (that chain was stopped for the RDMA A/B): wait for
# loom-switch-w32, then the U280-only regression vs build 3. Prints STAGE_B_DONE.
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
LI=$B/loom-switch-w32/hw/bitstreams/cyt_top.bit
while [ ! -f $LI ]; do grep -q -E 'EXIT [1-9]' $X/wait_switch_w32.log 2>/dev/null && { echo "BUILD switch FAILED"; echo STAGE_B_DONE; exit 1; }; sleep 60; done; sleep 30
echo "== $(date -u +%H:%M) regression of $LI"
OUT=$X/regress/20261028_loom-switch-w32; mkdir -p $OUT
cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv \
    bash examples/loom_switch/regress.sh $OUT --setup $LI none 2>&1 | tail -n 80
echo "STAGE_B_DONE $(date -u +%H:%M)"
