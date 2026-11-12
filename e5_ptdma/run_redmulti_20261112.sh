#!/usr/bin/env bash
# 2026-11-12 (owner: "do it"): two-rank rs + ar_ring at 1, 4, 16 MiB, 5 separate program starts per point and system (the
# 1-in-3 slow-reduction mode at 16 MiB is per start), systems alternating per round: Loom block (run_redloom2_20261028.sh,
# build_red, one setup) then RDMA (run_coll2fid_20261025.sh PARTS=rdma RVARS=hoststepf, build_hp, fresh setup per point) =
# the Fig 9 scripts/binaries; f6m images. Each round re-claims amy + rose (60 min). Plot = median over the 5 starts.
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
SZ="1048576 4194304 16777216"
for rep in 1 2 3 4 5; do
    for h in amy rose; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog claim --exclusive 60min loom > /dev/null 2>&1 && sudo hosthog hog > /dev/null 2>&1 && echo claimed || echo CLAIM FAILED')"; done
    echo "== $(date -u +%T) round $rep Loom"
    SIZES="$SZ" bash $X/e5_ptdma/run_redloom2_20261028.sh > $X/e5_ptdma/run_redmulti_loom_r$rep.log 2>&1
    grep -E "REDSHIFT (DONE|FAILED)|WARN" $X/e5_ptdma/run_redmulti_loom_r$rep.log | tail -2
    grep -q "REDSHIFT DONE" $X/e5_ptdma/run_redmulti_loom_r$rep.log || { echo "REDMULTI STOPPED: Loom round $rep"; exit 1; }
    echo "== $(date -u +%T) round $rep RDMA"
    PARTS=rdma RVARS=hoststepf COLLS="rs ar_ring" SIZES="$SZ" bash $X/e5_ptdma/run_coll2fid_20261025.sh > $X/e5_ptdma/run_redmulti_rdma_r$rep.log 2>&1
    grep -E "COLL2F (DONE|FAILED)|WARN" $X/e5_ptdma/run_redmulti_rdma_r$rep.log | tail -2
    grep -q "COLL2F DONE" $X/e5_ptdma/run_redmulti_rdma_r$rep.log || { echo "REDMULTI STOPPED: RDMA round $rep"; exit 1; }
done
for h in amy rose; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog release > /dev/null 2>&1 && echo released')"; done
echo "REDMULTI DONE $(date -Is)"
