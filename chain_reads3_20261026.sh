#!/usr/bin/env bash
# READ BUILD 3 chain (2026-10-26, owner's overnight loop continued): one after the other, each to its DONE:
#   1. test_build.sh: wait for build_oct26_reads3, stage it as loom-switch-reads3, set up amy + rose (V80 none), full U280
#      regression (regress.sh 3GLPRCS) against read build 2 (regress/20261025_loom-switch-reads)
#   2. e2/run_rdprobe_ra3_20261026.sh: default vs the first build's start vs off; gaps and back to back; CPU loads
#   3. e2/run_reads_20261026b.sh: the Fig 8 (d) read experiment (Loom + RDMA) on it
#   tmux new-session -d -s chain3 "bash /home/harshanavkis/loom-experiments/chain_reads3_20261026.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_reads3_20261026.log"
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote
export LOOM_HOG="off (NO_HOG)"
echo "CHAIN start $(date -Is)"
bash $C/scripts/fpga/test_build.sh switch build_oct26_reads3 loom-switch-reads3 $X/regress/20261025_loom-switch-reads/metrics.tsv 2>&1 \
    | tee $X/regress/test_build_reads3.log
[ -f $HOME/coyote-bitstreams/loom-switch-reads3/hw/bitstreams/cyt_top.bit ] || { echo "CHAIN FAILED: no staged image"; exit 1; }
echo "CHAIN regression done $(date -Is)"
bash $X/e2/run_rdprobe_ra3_20261026.sh 2>&1 | tee $X/e2/run_rdprobe_ra3.log
echo "CHAIN probe done $(date -Is)"
bash $X/e2/run_reads_20261026b.sh 2>&1 | tee $X/e2/run_reads_20261026b.log
echo "CHAIN DONE $(date -Is)"
