#!/usr/bin/env bash
# 2026-10-24: broadcast at 2 ranks (Loom block + RDMA registered/staged per point), after the 3-rank broadcast run, so that
# the collectives figure has bc at both rank counts. Same procedure as run_e5_stage_20261024.sh's other collectives.
X=/home/harshanavkis/loom-experiments
until grep -qE "COLL3 DONE|COLL3 FAILED" $X/e5_ptdma/run_coll3_bc.log 2>/dev/null; do sleep 60; done
COLLS=bc bash $X/e5_ptdma/run_e5_stage_20261024.sh 2>&1 | tee $X/e5_ptdma/run_e5_stage_bc.log
echo "BC2 DONE $(date -Is)"
