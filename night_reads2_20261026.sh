#!/usr/bin/env bash
# v2 (23:40): the build restarted as build_oct25_reads2 with the read-ahead depth fields (RD_CTL [21:16], [29:24]); v1 killed.
# READ BUILD night chain (owner 2026-10-25 ~23:00: "create a fix, if it is hardware test in simulation, start the build in
# tmux and test it when ready, and follow this loop until you have a solution"). One after the other, each to its DONE:
#   1. test_build.sh: wait for build_oct25_reads2 (tmux bit_build_oct25_reads2), stage it as loom-switch-reads, set up
#      amy + rose (V80 none), full U280 regression (regress.sh 3GLPRCS) against the stamp image's 20261023_ab_stamp_2
#   2. e2/run_rdprobe_ra_20261026.sh: read_probe, read-ahead on vs off, PTDMA 1 KiB .. 16 MiB + CPU loads
#   3. e2/run_reads_20261026.sh: the Fig 8 (d) read experiment (get_bench Loom + rdma_pingpong --read RDMA) on it
# Hosthog OFF (NO_HOG): LOOM_HOG set so test_build / regress do not claim.
#   tmux new-session -d -s night "bash /home/harshanavkis/loom-experiments/night_reads2_20261026.sh 2>&1 | tee /home/harshanavkis/loom-experiments/night_reads2_20261026.log"
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote
export LOOM_HOG="off (NO_HOG)"
echo "CHAIN start $(date -Is)"
bash $C/scripts/fpga/test_build.sh switch build_oct25_reads2 loom-switch-reads $X/regress/20261023_ab_stamp_2/metrics.tsv 2>&1 \
    | tee $X/regress/test_build_reads.log
[ -f $HOME/coyote-bitstreams/loom-switch-reads/hw/bitstreams/cyt_top.bit ] || { echo "CHAIN FAILED: no staged image"; exit 1; }
echo "CHAIN regression done $(date -Is)"
bash $X/e2/run_rdprobe_ra_20261026.sh 2>&1 | tee $X/e2/run_rdprobe_ra.log
echo "CHAIN probe done $(date -Is)"
bash $X/e2/run_reads_20261026.sh 2>&1 | tee $X/e2/run_reads_20261026.log
echo "CHAIN DONE $(date -Is)"
