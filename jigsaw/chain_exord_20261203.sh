#!/usr/bin/env bash
# 2026-12-03 (owner: "once it is done, please try it out"): the image with exact bytes and ordering (steps 1 + 2,
# build_dec03_exord, commit 2c6c9285) on amy + rose, as soon as the stager has staged it:
#   1 full regression, U280 only (regress.sh, v80 none), compared with f6m's (2026-10-30)
#   2 loom_bytes (U1 stores 1-8 B at every offset, U5 load sizes; f6m: 20261203_174617_bytes)
#   3 remote PTDMA r0-r4, register writes as 8 B pairs (11-17 / 12-03 numbers; head ahead of data should be 0)
#   4 remote PTDMA r0 r1 r3, register writes as 4 B stores (--w32)
#   5 VM: guest reads registers (regs); 6 VM: the guest's stock ptdma driver + dmatest (writes, DMA, MSI-X)
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments; J=$C/examples/jigsaw
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-exord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_exord_20261203.log 2>&1
echo "== $(date -u +%T) waiting for the stager (tmux waitexord)"
while tmux has-session -t waitexord 2>/dev/null; do sleep 60; done
tail -6 $X/wait_switch_exord.log
grep -q '^staged:' $X/wait_switch_exord.log && [ -f $IMG ] || { echo "CHAIN STOP: image not staged"; exit 1; }
cd $C
[ -z "$(git diff --stat 2c6c9285 HEAD -- hw cmake examples/loom_switch/hw)" ] || { echo "CHAIN STOP: HEAD's RTL differs from the image's source"; exit 1; }
echo "== $(date -u +%T) 1 regress"
COMPARE=$X/regress/20261030_loom-switch-f6m/metrics.tsv examples/loom_switch/regress.sh $X/regress/20261204_loom-switch-exord --setup $IMG none
echo "== $(date -u +%T) 2 bytes"
IMG=$IMG $J/scripts/run_bytes.sh
echo "== $(date -u +%T) 3 remote ptdma, 8 B pairs"
IMG=$IMG PARTS="r0 r1 r2 r3 r4" $J/scripts/run_remote_ptdma.sh
echo "== $(date -u +%T) 4 remote ptdma, 4 B stores"
IMG=$IMG AMY_EXTRA=--w32 PARTS="r0 r1 r3" $J/scripts/run_remote_ptdma.sh
echo "== $(date -u +%T) 5 vm regs"
IMG=$IMG $J/scripts/run_vm.sh regs
echo "== $(date -u +%T) 6 vm dmatest"
IMG=$IMG $J/scripts/run_vm.sh dmatest
echo "CHAIN DONE $(date -u +%T)"
