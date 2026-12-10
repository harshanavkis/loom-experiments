#!/usr/bin/env bash
# 2026-12-04: loom-switch-ord (commit 20fa5627: ORD_CTL + masked-write run in registers) on amy + rose, once staged:
#   A/B: rw 1 MiB x3000 (head ahead of data was 1-10 per 1,000 on exord): ORD off / rose quiet 64 / amy delay 500 / both
#   bytes (masked writes after the timing change), remote ptdma pairs r0-r4 and --w32 r0 r1 r3, VM dmatest, regression
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments; J=$C/examples/jigsaw
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-ord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_ord_20261204.log 2>&1
echo "== $(date -u +%T) waiting for the stager (tmux waitord)"
while tmux has-session -t waitord 2>/dev/null; do sleep 60; done
tail -6 $X/wait_switch_ord.log
grep -q '^staged:' $X/wait_switch_ord.log && [ -f $IMG ] || { echo "CHAIN STOP: image not staged"; exit 1; }
while tmux has-session -t chainro 2>/dev/null; do sleep 60; done      # the exord regression first
cd $C
[ -z "$(git diff --stat 20fa5627 HEAD -- hw cmake examples/loom_switch/hw)" ] || { echo "CHAIN STOP: HEAD's RTL differs from the image's source"; exit 1; }
ab() {   # ab <label> <dev extra> <amy extra>
    echo "== $(date -u +%T) A/B $1: rose [$2] amy [$3]"
    IMG=$IMG DEV_EXTRA="$2" AMY_EXTRA="$3" PARTS=rw SIZES=1048576 ITERS=3000 BW_ITERS=50 $J/scripts/run_remote_ptdma.sh \
        | grep -E 'size|ORD_CTL|turns with|quiet-wait|release delay|PASS|FAIL|RUN DONE'
}
ab off "" ""
ab rose_quiet64 "--ord-quiet 64" ""
ab amy_delay500 "" "--ord-delay 500"
ab both "--ord-quiet 64" "--ord-delay 500"
echo "== $(date -u +%T) bytes"
IMG=$IMG $J/scripts/run_bytes.sh
echo "== $(date -u +%T) remote ptdma, 8 B pairs, rose quiet 64"
IMG=$IMG DEV_EXTRA="--ord-quiet 64" PARTS="r0 r1 r2 r3 r4" $J/scripts/run_remote_ptdma.sh
echo "== $(date -u +%T) remote ptdma, 4 B stores, rose quiet 64"
IMG=$IMG DEV_EXTRA="--ord-quiet 64" AMY_EXTRA=--w32 PARTS="r0 r1 r3" $J/scripts/run_remote_ptdma.sh
echo "== $(date -u +%T) vm dmatest, rose quiet 64"
IMG=$IMG DEV_EXTRA="--ord-quiet 64" $J/scripts/run_vm.sh dmatest
echo "== $(date -u +%T) regress"
COMPARE=$X/regress/20261030_loom-switch-f6m/metrics.tsv examples/loom_switch/regress.sh $X/regress/20261204_loom-switch-ord --setup $IMG none
echo "CHAIN ORD DONE $(date -u +%T)"
