#!/usr/bin/env bash
# 2026-10-25 (replaces run_chain_coll2f_20261025.sh before it started anything): after the 3-rank sweep printed FID3 DONE,
# (1) a Fig 9 flag-in-data smoke test (run_fig9stage_20261025.sh TAG=smoke, a few points of every experiment; new code),
# (2) the 2-rank flag-in-data E5 rerun (owner OK). The full Fig 9 run is started by hand after the smoke is reviewed.
X=/home/harshanavkis/loom-experiments
echo "CHAIN waiting for FID3 DONE $(date -Is)"
until grep -q 'FID3 DONE' $X/run_fid3_20261025.log; do sleep 30; done
sleep 60
tmux has-session -t fid3 2>/dev/null && { echo "CHAIN STOP: tmux fid3 still exists $(date -Is)"; exit 1; }
echo "CHAIN start fig9 smoke $(date -Is)"
TAG=smoke E2SIZES="0 64 4096" E1SIZES="4096 1048576" E4POINTS="dispatch:0:7168 dispatch:1:7168 combine:16:14336" \
    bash $X/e5_ptdma/run_fig9stage_20261025.sh > $X/e5_ptdma/run_fig9smoke.log 2>&1
grep -E 'FIG9S|WARN|LOSS|redo|FAIL' $X/e5_ptdma/run_fig9smoke.log | tail -8
echo "CHAIN start coll2f $(date -Is)"
bash $X/e5_ptdma/run_coll2fid_20261025.sh > $X/e5_ptdma/run_coll2fid.log 2>&1
grep -E 'COLL2F|WARN' $X/e5_ptdma/run_coll2fid.log | tail -5
echo "CHAIN DONE $(date -Is)"
