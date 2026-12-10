#!/usr/bin/env bash
# 2026-12-04 (copy of chain_ra_20261204.sh started 16:20: its HEAD check ignores the static-region files and the TBs of f2f8eb28, which the ra image does not use): loom-switch-ra (commit 933cb4be: read-ahead new start rule, RD_CTL[10] = old rule), once staged and
# once the ord run (tmux chainord) is done: the full test_image.sh (with step ra: new vs old start rule, and the
# ORD_CTL A/B again), baseline = the ord run's regression.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-ra/hw/bitstreams/cyt_top.bit
BASE=$X/test_image/20261204_1251_loom-switch-ord/regress/metrics.tsv
exec >> $X/jigsaw/chain_ra2_20261204.log 2>&1
echo "== $(date -u +%T) waiting for the stager (tmux waitra) and the ord run (tmux chainord)"
while tmux has-session -t waitra 2>/dev/null || tmux has-session -t chainord 2>/dev/null; do sleep 60; done
tail -6 $X/wait_switch_ra.log
grep -q '^staged:' $X/wait_switch_ra.log && [ -f $IMG ] || { echo "CHAIN STOP: image not staged"; exit 1; }
cd $C
code=$(git diff 933cb4be HEAD -- hw cmake examples/loom_switch/hw ":!hw/hdl/static/qdma_wr_wrapper.sv" ":!hw/bd/ultrascale_plus/cr_pci_qdma.tcl" ":!hw/templates/ultrascale_plus/static_top_qdma_tmplt.txt" ":!hw/templates/versal/static_top_tmplt.txt" ":!examples/loom_switch/hw/tb" | grep -E '^[+-]' | grep -v -E '^(\+\+\+|---)' | grep -v -E '^[+-][[:space:]]*(\*|//|/\*)')
[ -z "$code" ] || { echo "CHAIN STOP: HEAD's RTL differs from the image's source in code:"; echo "$code" | head; exit 1; }
echo "HEAD vs 933cb4be in hw (static region and TBs excluded): comments only"
[ -f $BASE ] || BASE=$X/regress/20261204_loom-switch-exord_2/metrics.tsv
ORD_AB=1 examples/loom_switch/test_image.sh $IMG $BASE
echo "CHAIN RA DONE $(date -u +%T)"
