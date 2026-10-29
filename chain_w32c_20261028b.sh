#!/usr/bin/env bash
# 2026-10-28 13:15: resume of chain_w32c_20261028.sh after amy's JTAG programming hung twice before ag 256 KiB (13:01, 13:05;
# manual programming 13:09 worked). perf_rdma-w32c, PERPOINT=1 (fresh setup + one-way warm-up of every pair before every
# point, nstats after; as the paper's 20261025_1451_coll3). ag 1K-64K are in e5_ptdma/20261028_1249_coll3.
#   1a. 3 ranks ag 256K-16M   1b. 3 ranks a2a rs ar_ring bc, all sizes   2. 2 ranks (run_coll2fid)   3. QP curve
# Prints C1A_DONE, C1B_DONE, C2_DONE, C3_DONE, CHAIN_DONE.
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
RI=$B/perf_rdma-w32c/hw/bitstreams/cyt_top.bit
G='COLL3|LOSS|redo|WARN|FAILED|==|hoststepf (ag|a2a|rs|ar_ring|bc)|warm-up before|setup .*FAILED'
echo "== $(date -u +%H:%M) 1a. RDMA 3 ranks ag 256K-16M"
PERPOINT=1 PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI COLLS="ag" SIZES="262144 1048576 4194304 16777216" bash $X/e5_ptdma/run_coll3.sh 2>&1 | grep --line-buffered -E "$G"
echo "C1A_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 1b. RDMA 3 ranks a2a rs ar_ring bc"
PERPOINT=1 PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI COLLS="a2a rs ar_ring bc" bash $X/e5_ptdma/run_coll3.sh 2>&1 | grep --line-buffered -E "$G"
echo "C1B_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 2. RDMA 2 ranks"
PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI bash $X/e5_ptdma/run_coll2fid_20261025.sh 2>&1 | grep --line-buffered -E 'COLL2F|LOSS|redo|WARN|FAILED|==|hoststepf'
echo "C2_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 3. QP curve"
RDMA_IMG=$RI ROUNDS=3 bash $X/bidir/run_qpcurve_20261027.sh 2>&1
echo "C3_DONE $(date -u +%H:%M)"
echo "CHAIN_DONE $(date -u +%H:%M)"
