#!/usr/bin/env bash
# 2026-10-28 (owner ~12:20: "try it out when it is done"): the card-cap RDMA image perf_rdma-w32c (build_oct28_rdma_w32c,
# branch window32card 0b60c638: rdma_flow 32 per QP AND 32 over all QPs of a card). Copy of night_chain2_20261028.sh's
# RDMA steps, owner's order:
#   1. RDMA collectives, 3 ranks (amy, rose, clara): run_coll3.sh PERPOINT=1 PARTS=rdma RVARS=hoststepf (as the paper's run
#      20261025_1451_coll3: fresh setup + one-way warm-up of every pair before EVERY point, nstats after it; 12:55 restart:
#      the first start, like the night's w32 run 0454_coll3, used the default PERPOINT=0 = no warm-up, no nstats); on
#      perf_rdma-w32 every point from ag 4 MiB / a2a 16 MiB / rs 1 MiB up wedged (e5_ptdma/20261028_0454_coll3)
#   2. RDMA collectives, 2 ranks (amy, rose): run_coll2fid_20261025.sh PARTS=rdma RVARS=hoststepf (vs 20261028_0340_coll2f)
#   3. QP curve amy <-> rose, 1-4 QPs, both ways and one way: run_qpcurve_20261027.sh ROUNDS=3 (vs 20261028_0239_qpcurve)
# Every script does its own per-point fresh setup, one-way warm-up, nstats after every point, redo on loss.
# Waits for the waiter (tmux waitw32c) to stage the image. Prints W_STAGED, C1_DONE, C2_DONE, C3_DONE, CHAIN_DONE.
#   tmux new-session -d -s chainw32c "bash /home/harshanavkis/loom-experiments/chain_w32c_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_w32c_20261028.log"
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
RI=$B/perf_rdma-w32c/hw/bitstreams/cyt_top.bit
while [ ! -f $RI ]; do grep -q -E 'EXIT [1-9]|NOT staged' $X/wait_rdma_w32c.log 2>/dev/null && { echo "BUILD rdma w32c FAILED or not staged"; tail -5 $X/wait_rdma_w32c.log; echo CHAIN_DONE; exit 1; }; sleep 60; done
sleep 30; echo "W_STAGED $(date -u +%H:%M) $(md5sum < $RI | cut -c1-8)"; tail -8 $X/wait_rdma_w32c.log
echo "== $(date -u +%H:%M) 1. RDMA 3 ranks"
PERPOINT=1 PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI COLLS="ag a2a rs ar_ring bc" bash $X/e5_ptdma/run_coll3.sh 2>&1 | grep --line-buffered -E 'COLL3|LOSS|redo|WARN|FAILED|==|hoststepf (ag|a2a|rs|ar_ring|bc)'
echo "C1_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 2. RDMA 2 ranks"
PARTS=rdma RVARS=hoststepf RDMA_IMG=$RI bash $X/e5_ptdma/run_coll2fid_20261025.sh 2>&1 | grep --line-buffered -E 'COLL2F|LOSS|redo|WARN|FAILED|==|hoststepf'
echo "C2_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 3. QP curve"
RDMA_IMG=$RI ROUNDS=3 bash $X/bidir/run_qpcurve_20261027.sh 2>&1
echo "C3_DONE $(date -u +%H:%M)"
echo "CHAIN_DONE $(date -u +%H:%M)"
