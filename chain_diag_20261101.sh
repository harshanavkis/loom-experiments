#!/usr/bin/env bash
# chain_diag_20261101.sh (2026-11-01 ~00:25, owner "do whatever you want, fix this problem"): after the Loom 3-rank w32 run
# (run_l3w32_20261031.sh) printed L3W32 DONE, run in turn, each only after the previous printed DONE; stop on STOPPED/FAILED:
#   1 e5_ptdma/run_l3ab_20261101.sh   Loom 3 ranks window 16 vs 32 A/B (ag, a2a 1 KiB .. 16 MiB)
#   2 bidir/run_lpairbw_20261101.sh   Loom pairs both ways (amy-rose, rose-clara, amy-clara)
#   3 bidir/run_pairbw_20261031.sh    RDMA pairs both ways + AMD IOMMU counters
#   tmux new-session -d -s chaindiag "bash /home/harshanavkis/loom-experiments/chain_diag_20261101.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_diag_20261101.log"
set -u
X=/home/harshanavkis/loom-experiments
wait_done() {   # <log> <tag>: 0 on "<tag> DONE", 1 on STOPPED/FAILED
    until grep -qE "$2 (DONE|FAILED|STOPPED)" $1 2>/dev/null; do sleep 20; done
    grep -qE "$2 DONE" $1
}
step() {   # <script> <log> <tag>
    echo "== $(date -u +%T) start $1"
    bash $1 > $2 2>&1   # returns after the script's own cleanup
    grep -qE "$3 DONE" $2 && echo "== $(date -u +%T) $3 DONE" || { echo "CHAIN STOPPED: $3 did not finish (see $2)"; exit 1; }
}
echo "== $(date -u +%T) waiting for L3W32 DONE"
wait_done $X/e5_ptdma/run_l3w32_20261031.log L3W32 || { echo "CHAIN STOPPED: l3w32 did not finish"; exit 1; }
sleep 30   # its cleanup (ptq release, bench_env off) after the DONE line
step $X/e5_ptdma/run_l3ab_20261101.sh $X/e5_ptdma/run_l3ab_20261101.log L3AB
step $X/bidir/run_lpairbw_20261101.sh $X/bidir/run_lpairbw_20261101.log LPAIRBW
step $X/bidir/run_pairbw_20261031.sh $X/bidir/run_pairbw_20261031.log PAIRBW
echo "CHAIN END $(date -u +%T)"
