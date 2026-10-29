#!/usr/bin/env bash
# 2026-10-25: the command-FIFO guard (fault 2 fix) in rdma_colln: (1) 2 ranks, guard off/on, ag 1 KiB / 64 KiB / 16 MiB (cost
# check) -> e5_ptdma/run_cap2_guard.log; (2) 3 ranks, RDMA per step with the guard, ag + a2a at 64 KiB / 1 MiB / 16 MiB (where per
# step lost packets on 10-24), perf_rdma-stamp-noila -> e5_ptdma/run_coll3_guard.log.
#   tmux new-session -d -s gchain "bash /home/harshanavkis/loom-experiments/run_guard_chain_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/run_guard_chain_20261025.log"
X=/home/harshanavkis/loom-experiments
echo "GCHAIN step 1 $(date -Is)"
POINTS="ag:1024 ag:65536 ag:16777216" VARS="step stepg" bash $X/e5_ptdma/run_cap2_20261025.sh > $X/e5_ptdma/run_cap2_guard.log 2>&1
grep -E '^(step|stepg) |CAP2' $X/e5_ptdma/run_cap2_guard.log | cut -c1-200
echo "GCHAIN step 2 $(date -Is)"
RDMA_IMG=/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit PARTS=rdma PERPOINT=1 RVARS="hoststepg" \
    COLLS="ag a2a" SIZES="65536 1048576 16777216" bash $X/e5_ptdma/run_coll3.sh > $X/e5_ptdma/run_coll3_guard.log 2>&1
grep -E '^hoststepg|LOSS|COLL3|==' $X/e5_ptdma/run_coll3_guard.log | cut -c1-220
echo "GCHAIN DONE $(date -Is)"
