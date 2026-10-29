#!/usr/bin/env bash
# Night of 2026-10-23 (owner: "when the bitstream is ready test it out and have results ready"): the perf_rdma stamp image
# without the ILA (Coyote 61e8c24d, build_oct23_rdma_stamp_noila -> ~/coyote-bitstreams/perf_rdma-stamp-noila) with the Loom
# stamp image (loom-switch-stamp). One step after the other, each a script that claims the hosts itself; a failed step is
# logged and the next one runs. ce_colln / rdma_colln send to peers in rotated order (k+1, k+2, ...) since 2026-10-23.
#   1. wait for the staged RDMA image
#   2. RDMA A/B smoke: old perf_rdma-qdma vs the new image (run_rdma_smoke_20261022.sh)
#   3. stamped 8 B breakdown, Loom + RDMA blocks (e2/run_stamps_20261022.sh; then stamps_breakdown.py by hand)
#   4. 3 ranks amy/rose/clara, timed: Loom + RDMA (host acked), every collective 1 KiB-16 MiB (run_coll3.sh PARTS="loom rdma")
#   5. 4 ranks amy/rose 2 each, functional, RDMA up to 8 MiB (run_coll4.sh)
#   bash ~/loom-experiments/night_20261023.sh   (on clara, in tmux night2) -> ~/loom-experiments/night_20261023.log
set -u
E=/home/harshanavkis/loom-experiments
LS=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit
RS=/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit
say() { echo "NIGHT2 $(date -u +%T) $*"; }
say "1. waiting for $RS"
while [ ! -f $RS ]; do
    tmux has-session -t bit_build_oct23_rdma_stamp_noila 2>/dev/null || { sleep 180; [ -f $RS ] && break; say "build ended without $RS"; exit 1; }
    sleep 60
done
say "1. staged: $(md5sum $RS | cut -c1-8)"

say "2. RDMA A/B smoke"
NEW_IMG=$RS bash $E/e5_ptdma/run_rdma_smoke_20261022.sh > $E/e5_ptdma/run_rdma_smoke_noila.log 2>&1
say "2. exit $? ($(grep -E 'RSMOKE (DONE|FAILED)' $E/e5_ptdma/run_rdma_smoke_noila.log | tr '\n' ' '))"

say "3. stamped 8 B breakdown, Loom + RDMA"
LOOM_IMG=$LS RDMA_IMG=$RS bash $E/e2/run_stamps_20261022.sh > $E/e2/run_stamps_noila.log 2>&1
say "3. exit $? ($(grep -E 'BREAKDOWN (DONE|FAILED)' $E/e2/run_stamps_noila.log | tr '\n' ' '))"

say "4. 3 ranks, Loom + RDMA, timed"
PARTS="loom rdma" LOOM_IMG=$LS RDMA_IMG=$RS bash $E/e5_ptdma/run_coll3.sh > $E/e5_ptdma/run_coll3_noila.log 2>&1
say "4. exit $? ($(grep -E 'COLL3 (DONE|FAILED)' $E/e5_ptdma/run_coll3_noila.log | tr '\n' ' '))"

say "5. 4 ranks, functional, RDMA up to 8 MiB"
LOOM_IMG=$LS RDMA_IMG=$RS RSIZES="4096 65536 1048576 8388608" bash $E/e5_ptdma/run_coll4.sh > $E/e5_ptdma/run_coll4_noila.log 2>&1
say "5. exit $? ($(grep -E 'COLL4 (DONE|FAILED)' $E/e5_ptdma/run_coll4_noila.log | tr '\n' ' '))"
say "NIGHT2 DONE"
