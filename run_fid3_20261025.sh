#!/usr/bin/env bash
# 2026-10-25 (owner: flag in the data for both systems, 3 ranks, then plots): (1) RDMA quick check on the 10-24 failing points
# (per step + flag-in-data + guard; ag, a2a x 64 KiB / 1 MiB / 16 MiB); only if every point passes: (2) Loom --verify
# --flag-in-data (ordering) + Loom PTDMA acked flag-in-data, all collectives and sizes, then RDMA registered + staged, all
# collectives and sizes (fresh setup per point). Images as 10-24: loom-switch-stamp, perf_rdma-stamp-noila.
#   tmux new-session -d -s fid3 "bash /home/harshanavkis/loom-experiments/run_fid3_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/run_fid3_20261025.log"
X=/home/harshanavkis/loom-experiments
B=/home/harshanavkis/coyote-bitstreams
export LOOM_IMG=$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit
echo "FID3 step 1 (RDMA quick check) $(date -Is)"
PARTS=rdma PERPOINT=1 RVARS=hoststepf COLLS="ag a2a" SIZES="65536 1048576 16777216" bash $X/e5_ptdma/run_coll3.sh > $X/e5_ptdma/run_coll3_fidcheck.log 2>&1
grep -E '^hoststepf|LOSS|WARN|COLL3' $X/e5_ptdma/run_coll3_fidcheck.log | cut -c1-200
if grep -qE 'WARN|LOSS|FAILED' $X/e5_ptdma/run_coll3_fidcheck.log || ! grep -q 'COLL3 DONE' $X/e5_ptdma/run_coll3_fidcheck.log; then
    echo "FID3 STOP: the quick check lost packets or failed"; exit 1; fi
echo "FID3 step 2 (Loom verify + Loom + RDMA, all) $(date -Is)"
PARTS="verify3f loom rdma" LVARS=ptdmaackedfid LBCX="" RVARS="hoststepf hoststagedstepf" PERPOINT=1 COLLS="ag a2a rs ar_ring bc" \
    bash $X/e5_ptdma/run_coll3.sh > $X/e5_ptdma/run_coll3_fid.log 2>&1
grep -E 'COLL3|WARN' $X/e5_ptdma/run_coll3_fid.log | tail -5
echo "FID3 DONE $(date -Is)"
