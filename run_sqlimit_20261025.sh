#!/usr/bin/env bash
# 2026-10-25: is the one-way "lost completions" = posted WRs dropped beyond ~64 outstanding per card? (stamp run: 120 posted,
# 104 started by the shell, all 104 acked; rdma_pingpong 10-07: bursts >= 65 posts lose a WRITE). rdma_mqp one-way 1 MiB,
# uncapped: 3 QPs --sq 21 (63) / --sq 22 (66), 4 QPs --sq 16 (64) / --sq 17 (68), each via run_mqp_cap_20261025.sh (fresh setup).
# Waits for CHAIN DONE.
X=/home/harshanavkis/loom-experiments
while ! grep -q 'CHAIN DONE' $X/run_chain_20261025.log 2>/dev/null; do sleep 30; done
while tmux has-session -t chain 2>/dev/null; do sleep 10; done
for v in "3 21" "3 22" "4 16" "4 17"; do set -- $v
    echo "== $(date -u +%T) one-way 1 MiB, $1 QPs, --sq $2 ($(( $1 * $2 )) outstanding)"
    MQPARGS="--sq $2" DIRS=oneway SIZES=1048576 QPS=$1 bash $X/e5_ptdma/run_mqp_cap_20261025.sh > $X/e5_ptdma/run_sqlimit_q$1_sq$2.log 2>&1
    grep -E '^oneway|QP [0-9] ctid|MQP (DONE|FAILED)' $X/e5_ptdma/run_sqlimit_q$1_sq$2.log
done
echo "SQLIMIT DONE $(date -Is)"
