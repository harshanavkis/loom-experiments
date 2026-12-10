#!/usr/bin/env bash
# 2026-12-04, loom-switch-exord: r3 wr 1 MiB showed the head register ahead of the data in 10 of 1,000 copies (the
# ordering of step 2 should make it 0). Suspect: relaxed ordering (Loom's driver enables it on the U280; a completion
# copies RO from its request, and an RO completion may pass earlier posted writes). Same run, RO on / off at rose /
# off at both; then --w32 again (order fixed), then the full regression (ptdma_q for 6.18.63 now installed).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments; J=$C/examples/jigsaw
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-exord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_ro_20261204.log 2>&1
cd $C
for ro in "" "rose" "amy rose"; do
    echo "== $(date -u +%T) rw 1 MiB x3000, relaxed ordering off at: [${ro}]"
    IMG=$IMG RO_OFF="$ro" PARTS=rw SIZES=1048576 ITERS=3000 BW_ITERS=50 $J/scripts/run_remote_ptdma.sh | grep -E 'U280 DevCtl|size|PASS|FAIL|RUN DONE'
done
echo "== $(date -u +%T) w32 (order fixed) r0 r1 r3"
IMG=$IMG AMY_EXTRA=--w32 PARTS="r0 r1 r3" $J/scripts/run_remote_ptdma.sh | grep -E '^==|size|PASS|FAIL|RUN DONE|queue init|write HEAD|order'
echo "== $(date -u +%T) regress (2nd)"
COMPARE=$X/regress/20261030_loom-switch-f6m/metrics.tsv examples/loom_switch/regress.sh $X/regress/20261204_loom-switch-exord_2 --setup $IMG none
echo "CHAIN RO DONE $(date -u +%T)"
