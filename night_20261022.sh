#!/usr/bin/env bash
# The night of 2026-10-22 (owner: track the builds, run them once ready, fix + rebuild/retest bugs; never the V80s).
# One step after the other, each a script that claims the hosts itself; a failed step is logged and the next one runs.
#   1. wait for the 4-rank functional run (tmux coll4) to end
#   2. U280-only regression on today's standard Loom image = the baseline (regress.sh ... --setup U280_LOOM none)
#   3. wait for ~/coyote-bitstreams/loom-switch-stamp, then test_build.sh switch build_oct22_stamp (regression vs 2)
#   4. wait for ~/coyote-bitstreams/perf_rdma-stamp, then the RDMA A/B smoke (run_rdma_smoke_20261022.sh)
#   5. the stamped 8 B breakdown on both new images (e2/run_stamps_20261022.sh)
#   6. 4 ranks on both new images, RDMA up to 8 MiB (e5_ptdma/run_coll4.sh with LOOM_IMG/RDMA_IMG/RSIZES)
#   bash ~/loom-experiments/night_20261022.sh   (on clara, in tmux night) -> ~/loom-experiments/night_20261022.log
set -u
E=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; source $E/images.sh
LS=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit
RS=/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp/hw/bitstreams/cyt_top.bit
say() { echo "NIGHT $(date -u +%T) $*"; }
waitfor() {   # <file> <build tmux session>: the staged image, or give up when the build is gone without it
    while [ ! -f "$1" ]; do
        tmux has-session -t "$2" 2>/dev/null || { sleep 120; [ -f "$1" ] && return 0; say "build $2 ended without $1"; return 1; }
        sleep 60
    done
}
say "1. waiting for the 4-rank run"
while tmux has-session -t coll4 2>/dev/null; do sleep 60; done
say "1. done: $(grep -E 'COLL4 (DONE|FAILED)' $E/e5_ptdma/run_coll4.log | tail -1)"

BASE=$E/regress/$(date -u +%Y%m%d)_base-qdma64-nov80
say "2. baseline regression on $U280_LOOM -> $BASE"
$C/examples/loom_switch/regress.sh $BASE --setup $U280_LOOM none > $BASE.log 2>&1; say "2. exit $? ($(grep -cE 'CHECK|ABORT' $BASE.log) CHECK/ABORT lines)"

say "3. waiting for $LS"
if waitfor $LS bit_build_oct22_stamp; then
    HOG_MIN=60 $C/scripts/fpga/test_build.sh switch build_oct22_stamp loom-switch-stamp $BASE/metrics.tsv > $E/regress/test_build_stamp.log 2>&1
    say "3. test_build exit $? ($(grep -E 'metric\(s\) to CHECK|ABORT|REGRESS DONE' $E/regress/test_build_stamp.log | tr '\n' ' '))"
else say "3. skipped (no Loom stamp image)"; fi

say "4. waiting for $RS"
if waitfor $RS bit_build_oct22_rdma_stamp; then
    NEW_IMG=$RS bash $E/e5_ptdma/run_rdma_smoke_20261022.sh > $E/e5_ptdma/run_rdma_smoke.log 2>&1
    say "4. rsmoke exit $? ($(grep -E 'RSMOKE (DONE|FAILED)|LOSS|FAILED' $E/e5_ptdma/run_rdma_smoke.log | head -3 | tr '\n' ' '))"
else say "4. skipped (no RDMA stamp image)"; fi

if [ -f $LS ] && [ -f $RS ]; then
    say "5. stamped 8 B breakdown"
    LOOM_IMG=$LS RDMA_IMG=$RS bash $E/e2/run_stamps_20261022.sh > $E/e2/run_stamps.log 2>&1
    say "5. exit $? ($(grep -E 'BREAKDOWN (DONE|FAILED)' $E/e2/run_stamps.log | tr '\n' ' '))"
    say "6. 4 ranks on the new images, RDMA up to 8 MiB"
    LOOM_IMG=$LS RDMA_IMG=$RS RSIZES="4096 65536 1048576 8388608" bash $E/e5_ptdma/run_coll4.sh > $E/e5_ptdma/run_coll4_new.log 2>&1
    say "6. exit $? ($(grep -E 'COLL4 (DONE|FAILED)' $E/e5_ptdma/run_coll4_new.log | tr '\n' ' '))"
else say "5, 6 skipped (images missing)"; fi
say "NIGHT DONE"
