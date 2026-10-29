#!/usr/bin/env bash
# A/B of the U280-only regression (ptdma_put_4096_landed -11.6% CHECK on loom-switch-stamp vs loom-switch-qdma64, 2026-10-23):
# interleaved base, stamp, base, stamp, each a fresh setup through regress.sh (same harness, hosthog + bench_env inside).
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/regress
BASE=/home/harshanavkis/coyote-bitstreams/loom-switch-qdma64/hw/bitstreams/cyt_top.bit
STAMP=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit
for i in 1 2; do for v in base stamp; do
    img=$BASE; [ $v = stamp ] && img=$STAMP
    O=$R/20261023_ab_${v}_$i; echo "AB $(date -u +%T) $v $i -> $O"
    $C/examples/loom_switch/regress.sh $O --setup $img none > $O.log 2>&1; echo "AB $v $i exit $?"
done; done
echo "AB DONE"; grep -H 'ptdma_put_4096_landed\|ptdma_put_1048576_landed\|uwin_probe' $R/20261023_ab_*/metrics.tsv
