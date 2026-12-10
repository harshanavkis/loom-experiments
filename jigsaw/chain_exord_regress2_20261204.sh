#!/usr/bin/env bash
# 2026-12-04: rerun the full U280 regression on loom-switch-exord after chainexord: the first run stopped at the PTDMA
# steps because ~/loom-experiments/ptdma_q had no module for the hosts' kernel 6.18.63 (built 04:42 from
# examples/loom_switch/ptdma, installed as ptdma_q.ko.k6.18.63).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-exord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_exord_regress2_20261204.log 2>&1
echo "== $(date -u +%T) waiting for chainexord"
while tmux has-session -t chainexord 2>/dev/null; do sleep 60; done
cd $C
echo "== $(date -u +%T) regress (2nd)"
COMPARE=$X/regress/20261030_loom-switch-f6m/metrics.tsv examples/loom_switch/regress.sh $X/regress/20261204_loom-switch-exord_2 --setup $IMG none
echo "REGRESS2 DONE $(date -u +%T)"
