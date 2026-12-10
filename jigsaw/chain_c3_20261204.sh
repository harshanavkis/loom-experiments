#!/usr/bin/env bash
# 2026-12-04: loom-switch-c3 (commit f2f8eb28: static + shell; host write done = written (axis_c2h_dmawr_cmp), and
# the read-ahead rule of 933cb4be), once staged and once the ra run (tmux chainra2) is done: the new static checkpoint
# is staged for later shell builds, then the full test_image.sh with the C3 A/B at 30,000 copies (ORD_AB=1
# ORD_N=30000: the polled head should never be ahead of the data, even with ORD_CTL off), baseline = the ra run's
# regression (host write bandwidth: every host write now completes on the write completion).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-c3/hw/bitstreams/cyt_top.bit
B=$C/examples/loom_switch/hw/build_dec04_c3
exec >> $X/jigsaw/chain_c3_20261204.log 2>&1
echo "== $(date -u +%T) waiting for the stager (tmux waitc3) and the ra run (tmux chainra2)"
while tmux has-session -t waitc3 2>/dev/null || tmux has-session -t chainra2 2>/dev/null; do sleep 60; done
tail -6 $X/wait_switch_c3.log
grep -q '^staged:' $X/wait_switch_c3.log && [ -f $IMG ] || { echo "CHAIN STOP: image not staged"; exit 1; }
S=/home/harshanavkis/coyote-bitstreams/loom-switch-c3/static
mkdir -p $S && cp -n $B/checkpoints/static_routed_locked.dcp $S/static_routed_locked_u280.dcp && md5sum $S/static_routed_locked_u280.dcp
cd $C
code=$(git diff f2f8eb28 HEAD -- hw cmake examples/loom_switch/hw ":!examples/loom_switch/hw/tb" | grep -E '^[+-]' | grep -v -E '^(\+\+\+|---)' | grep -v -E '^[+-][[:space:]]*(\*|//|/\*)')
[ -z "$code" ] || { echo "CHAIN STOP: HEAD's RTL differs from the image's source in code:"; echo "$code" | head; exit 1; }
echo "HEAD vs f2f8eb28 in hw: comments only"
BASE=$(ls $X/test_image/*_loom-switch-ra/regress/metrics.tsv 2>/dev/null | tail -1)
[ -n "$BASE" ] || BASE=$X/test_image/20261204_1251_loom-switch-ord/regress/metrics.tsv
echo "baseline $BASE"
ORD_AB=1 ORD_N=30000 examples/loom_switch/test_image.sh $IMG $BASE
echo "CHAIN C3 DONE $(date -u +%T)"
