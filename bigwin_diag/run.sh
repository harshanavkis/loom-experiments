#!/usr/bin/env bash
# loom_bigwin by hand on the cards as set up (no setup): streaming stores, then 8 B stores
set -u
REPO=/scratch/harshanavkis/loom-proj/Coyote; SW=$REPO/examples/loom_switch/sw/build
OUT=/home/harshanavkis/loom-experiments/bigwin_diag/$(date -u +%Y%m%d_%H%M); mkdir -p $OUT
source $REPO/scripts/fpga/hosthog_loom.sh
hog_claim 20 amy rose || exit 1
for h in amy rose; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/ || exit 1; done
p=22700
for mode in stream u64; do
    ssh -n rose.dos.cit.tum.de "cd $SW && sudo stdbuf -oL timeout 200 ./loom_bigwin --mem --port $p" > $OUT/mem_$mode.log 2>&1 & sp=$!
    sleep 3
    ssh -n amy.dos.cit.tum.de "cd $SW && sudo stdbuf -oL timeout 190 ./loom_bigwin --probe 131.159.102.21 --port $p $([ $mode = u64 ] && echo --u64)" > $OUT/probe_$mode.log 2>&1
    wait $sp; p=$((p + 20))
    echo "== $mode"; grep -E "bulk|BIGWIN|FAIL" $OUT/probe_$mode.log
done
echo "logs $OUT"
