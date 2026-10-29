#!/usr/bin/env bash
# 2026-10-25 chain after test B (cap2): (1) rdma_mqp both ways + one-way, 1-4 QPs, 64 KiB / 1 MiB, --cap 131072 (the 128 KiB cap
# kept 2-rank throughput: ag 16 MiB 1548 vs 1541 us) -> e5_ptdma/run_mqp_cap128.log; (2) stamp diagnostic (+ capped 128 KiB q4)
# -> e5_ptdma/run_mqp_stamps.log; (3) reads -> e2/run_reads.log. Each step starts after the previous one returned.
#   tmux new-session -d -s chain "bash /home/harshanavkis/loom-experiments/run_chain_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/run_chain_20261025.log"
X=/home/harshanavkis/loom-experiments
while ! grep -qE 'CAP2 (DONE|FAILED)' $X/e5_ptdma/run_cap2.log 2>/dev/null; do sleep 30; done
while tmux has-session -t cap2 2>/dev/null; do sleep 10; done
echo "CHAIN step 1 $(date -Is)"
MQPARGS="--cap 131072" bash $X/e5_ptdma/run_mqp_cap_20261025.sh > $X/e5_ptdma/run_mqp_cap128.log 2>&1
tail -2 $X/e5_ptdma/run_mqp_cap128.log
echo "CHAIN step 2 $(date -Is)"
STPTS="both:1048576:1: both:1048576:2: both:1048576:4: both:1048576:4:--cap_65536 both:1048576:4:--cap_131072 oneway:1048576:3:" \
    bash $X/e5_ptdma/run_mqp_stamps_20261025.sh > $X/e5_ptdma/run_mqp_stamps.log 2>&1
tail -2 $X/e5_ptdma/run_mqp_stamps.log
echo "CHAIN step 3 $(date -Is)"
NOWAIT=1 bash $X/e2/run_reads_20261025.sh > $X/e2/run_reads.log 2>&1
tail -2 $X/e2/run_reads.log
echo "CHAIN DONE $(date -Is)"
