#!/usr/bin/env bash
# 2026-10-28 03:28 (night): rose was rebooted (driver oops, recover_u280.sh); wait until rose answers with its U280 (913f) on
# the bus, then for loom-switch-w32, then the U280-only regression vs build 3. Prints STAGE_B_DONE.
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; LI=/home/harshanavkis/coyote-bitstreams/loom-switch-w32/hw/bitstreams/cyt_top.bit
for i in $(seq 1 40); do
    timeout 20 ssh -o ConnectTimeout=10 -n rose.dos.cit.tum.de "lspci -d 10ee: | grep -q 913f" 2>/dev/null && { echo "rose up $(date -u +%H:%M)"; break; }
    sleep 30
done
while [ ! -f $LI ]; do grep -q -E 'EXIT [1-9]' $X/wait_switch_w32.log 2>/dev/null && { echo "BUILD switch FAILED"; echo STAGE_B_DONE; exit 1; }; sleep 60; done; sleep 30
echo "== $(date -u +%H:%M) regression of $LI"
RO=$X/regress/20261028_loom-switch-w32; mkdir -p $RO
cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv \
    bash examples/loom_switch/regress.sh $RO --setup $LI none 2>&1 | tail -n 80
echo "STAGE_B_DONE $(date -u +%H:%M)"
