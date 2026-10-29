#!/usr/bin/env bash
# 2026-10-28 03:45 (night, owner authorized): window-32 RDMA image for Fig 9, then the Loom image's regression.
#   1. RDMA collectives, 2 ranks (amy, rose): run_coll2fid_20261025.sh PARTS=rdma RVARS=hoststepf (the paper's variant)
#   2. RDMA collectives, 3 ranks (+ clara): run_coll3.sh PARTS=rdma RVARS=hoststepf, Fig 9's collectives
#   3. wait for loom-switch-w32, U280-only regression vs build 3
# Prints C1_DONE, C2_DONE, STAGE_B_DONE.
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
RI=$B/perf_rdma-w32/hw/bitstreams/cyt_top.bit; LI=$B/loom-switch-w32/hw/bitstreams/cyt_top.bit
echo "== $(date -u +%H:%M) 1. RDMA 2 ranks"
PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI bash $X/e5_ptdma/run_coll2fid_20261025.sh 2>&1 | grep -E 'COLL2F|LOSS|redo|WARN|FAILED|==' | tail -n 30
echo "C1_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 2. RDMA 3 ranks"
PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI COLLS="ag a2a rs ar_ring bc" bash $X/e5_ptdma/run_coll3.sh 2>&1 | grep -E 'COLL3|LOSS|redo|WARN|FAILED|==' | tail -n 30
echo "C2_DONE $(date -u +%H:%M)"
while [ ! -f $LI ]; do grep -q -E 'EXIT [1-9]' $X/wait_switch_w32.log 2>/dev/null && { echo "BUILD switch FAILED"; echo STAGE_B_DONE; exit 1; }; sleep 60; done; sleep 30
echo "== $(date -u +%H:%M) 3. regression of $LI"
RO=$X/regress/20261028_loom-switch-w32; mkdir -p $RO
cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv \
    bash examples/loom_switch/regress.sh $RO --setup $LI none 2>&1 | tail -n 80
echo "STAGE_B_DONE $(date -u +%H:%M)"
