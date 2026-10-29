#!/usr/bin/env bash
# The staging-copy sessions of 2026-10-24, in order (each script claims hosthog, sets up bench_env and cleans up itself):
#   1. stamped 8 B breakdown, Loom + RDMA write / stage / cqe / read (loom-switch-stamp, perf_rdma-stamp-noila)
#   2. E5 2 ranks: Loom block + RDMA registered / staged, a fresh setup per point and variant (standard images)
#   3. E5 3 ranks (amy, rose, clara): verify3 + Loom ptdma --acked block + RDMA registered / staged per point (stamp images)
# STEPS="1 2 3" (default) picks steps.
#   tmux new-session -d -s stage "bash /home/harshanavkis/loom-experiments/run_stage_chain_20261024.sh 2>&1 | tee /home/harshanavkis/loom-experiments/run_stage_chain.log"
set -u
X=/home/harshanavkis/loom-experiments
B=/home/harshanavkis/coyote-bitstreams
STEPS=${STEPS:-1 2 3}
step() { [[ " $STEPS " == *" $1 "* ]]; }
if step 1; then
    echo "== $(date -u +%T) CHAIN step 1: stamped breakdown"
    bash $X/e2/run_stamps_20261022.sh 2>&1 | tee $X/e2/run_stamps_stage.log
fi
if step 2; then
    echo "== $(date -u +%T) CHAIN step 2: E5 2 ranks"
    bash $X/e5_ptdma/run_e5_stage_20261024.sh 2>&1 | tee $X/e5_ptdma/run_e5_stage.log
fi
if step 3; then
    echo "== $(date -u +%T) CHAIN step 3: E5 3 ranks"
    PARTS="verify3 loom rdma" LVARS=ptdmaacked RVARS="hostacked hoststaged" PERPOINT=1 COLLS="ag a2a rs ar_ring" HOG_MIN=360 \
      LOOM_IMG=$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit \
      bash $X/e5_ptdma/run_coll3.sh 2>&1 | tee $X/e5_ptdma/run_coll3_stage.log
fi
echo "CHAIN DONE $(date -Is)"
