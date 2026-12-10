#!/usr/bin/env bash
# 2026-12-04: loom-switch-ord (commit 20fa5627: ORD_CTL + masked-write run in registers), once staged: the full
# test_image.sh with the ORD_CTL A/B (the 1 MiB polled case: off / rose quiet 64 / amy delay 500 / both).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-ord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_ord2_20261204.log 2>&1
echo "== $(date -u +%T) waiting for the stager (tmux waitord)"
while tmux has-session -t waitord 2>/dev/null; do sleep 60; done
tail -6 $X/wait_switch_ord.log
grep -q '^staged:' $X/wait_switch_ord.log && [ -f $IMG ] || { echo "CHAIN STOP: image not staged"; exit 1; }
cd $C
# HEAD may differ from the image's source (20fa5627) only in comment lines (c2c20d8f-style doc path updates)
code=$(git diff 20fa5627 HEAD -- hw cmake examples/loom_switch/hw | grep -E '^[+-]' | grep -v -E '^(\+\+\+|---)' | grep -v -E '^[+-][[:space:]]*(\*|//|/\*)')
[ -z "$code" ] || { echo "CHAIN STOP: HEAD's RTL differs from the image's source in code:"; echo "$code" | head; exit 1; }
echo "HEAD vs 20fa5627 in hw: comments only"
ORD_AB=1 examples/loom_switch/test_image.sh $IMG $X/regress/20261204_loom-switch-exord_2/metrics.tsv
echo "CHAIN ORD2 DONE $(date -u +%T)"
