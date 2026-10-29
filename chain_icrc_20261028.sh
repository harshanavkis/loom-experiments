#!/usr/bin/env bash
# 2026-10-28 ~15:15 (owner: "check the model against 2 ranks, and just run the 3 ranks as before"): the icrc-fix Loom image
# loom-switch-icrc (build_oct28_icrc, branch icrc-fast 5b97226c: window32card + icrc fix). 3 ranks stay on the 10-25
# window-16 sessions; RDMA 2 ranks = 20261028_0340_coll2f (perf_rdma-w32).
#   0. wait for the pairs run (tmux pairs) and the staged image (waiter tmux waiticrc)
#   1. full regression: regress.sh --setup <image> none, compared with the loom-switch-w32 regression
#   2. Loom Fig 9, 2 ranks: run_lstep_w32_20261028.sh PARTS="verify2 loom2" LOPT="--window 32" (verify points 4 KiB ..
#      1 MiB first, then sizes ascending = the warm-up order that never reset a host)
# Prints W_STAGED, REG_DONE, LSTEP_DONE, CHAIN_DONE.
#   tmux new-session -d -s chainicrc "bash /home/harshanavkis/loom-experiments/chain_icrc_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_icrc_20261028.log"
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
LI=$B/loom-switch-icrc/hw/bitstreams/cyt_top.bit
while tmux has-session -t pairs 2>/dev/null; do sleep 30; done
while [ ! -f $LI ]; do grep -q -E 'EXIT [1-9]|NOT staged' $X/wait_switch_icrc.log 2>/dev/null && { echo "BUILD icrc FAILED or not staged"; tail -5 $X/wait_switch_icrc.log; echo CHAIN_DONE; exit 1; }; sleep 60; done
sleep 30; echo "W_STAGED $(date -u +%H:%M) $(md5sum < $LI | cut -c1-8)"; tail -6 $X/wait_switch_icrc.log
echo "== $(date -u +%H:%M) 1. regression of $LI"
RO=$X/regress/20261028_loom-switch-icrc; mkdir -p $RO
cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261028_loom-switch-w32/metrics.tsv \
    bash examples/loom_switch/regress.sh $RO --setup $LI none 2>&1 | tail -n 80
echo "REG_DONE $(date -u +%H:%M)"
echo "== $(date -u +%H:%M) 2. Loom Fig 9, 2 ranks, window 32"
LOOM_IMG=$LI PARTS="verify2 loom2" LOPT="--window 32" bash $X/e5_ptdma/run_lstep_w32_20261028.sh 2>&1 | grep --line-buffered -E 'LSTEP|LOSS|WARN|FAILED|==|stepfid'
echo "LSTEP_DONE $(date -u +%H:%M)"
echo "CHAIN_DONE $(date -u +%H:%M)"
