#!/usr/bin/env bash
# 2026-10-25 (owner OK): start the 2-rank flag-in-data E5 rerun only after the 3-rank sweep printed FID3 DONE (its cleanup ran)
X=/home/harshanavkis/loom-experiments
echo "CHAIN waiting for FID3 DONE $(date -Is)"
until grep -q 'FID3 DONE' $X/run_fid3_20261025.log; do sleep 30; done
sleep 60
tmux has-session -t fid3 2>/dev/null && { echo "CHAIN STOP: tmux fid3 still exists $(date -Is)"; exit 1; }
echo "CHAIN start coll2f $(date -Is)"
bash $X/e5_ptdma/run_coll2fid_20261025.sh > $X/e5_ptdma/run_coll2fid.log 2>&1
grep -E 'COLL2F|WARN' $X/e5_ptdma/run_coll2fid.log | tail -5
echo "CHAIN DONE $(date -Is)"
