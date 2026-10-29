#!/usr/bin/env bash
# 4 ranks (2 per card, amy + rose) RDMA with --post-lock (2026-10-24, owner: test it first, then the 3-rank runs): the ranks
# of a host serialize their posts (CREED's single-poster pattern). Control = e5_ptdma/20261024_0025_coll4 (same image,
# collectives and sizes, no lock: fails wherever both processes of a card post). Starts when the staging chain reaches
# step 3 (whose run_coll3.sh waits on ~/loom-experiments/WAIT_LOCK4) and removes WAIT_LOCK4 when it ends, pass or fail.
#   tmux new-session -d -s lock4 "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_lock4_20261024.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_lock4.log"
X=/home/harshanavkis/loom-experiments
trap 'rm -f $X/WAIT_LOCK4' EXIT
until grep -q "CHAIN step 3" $X/run_stage_chain.log; do sleep 30; done
echo "== $(date -u +%T) step 2 done, 4 ranks RDMA with --post-lock"
PARTS=rdma RT=$X/perf_rdma_landing/build_lock RARGS="--host --acked --post-lock" RSIZES="4096 65536 1048576 8388608" \
  RDMA_IMG=/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit \
  bash $X/e5_ptdma/run_coll4.sh
echo "LOCK4 DONE $(date -Is)"
