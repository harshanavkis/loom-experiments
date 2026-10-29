#!/usr/bin/env bash
# wait for run_coll2_ptdma.sh (PARTS loom rdma) to end, rebuild the RDMA tools, start run_coll2_acked.sh
L=$HOME/loom-experiments/e5_ptdma/run_timed.log
until grep -q "E5PT DONE\|E5PT FAILED" $L; do sleep 20; done
grep -q "E5PT FAILED" $L && { echo "HANDOVER: previous session FAILED, acked session not started"; exit 1; }
cd $HOME/loom-experiments/perf_rdma_landing/build_hp && timeout 600 nix-shell /scratch/harshanavkis/loom-proj/Coyote/shell.nix --run "make rdma_coll rdma_colln 2>&1" 2>&1 | grep -E "error|Built target rdma"
grep -q "Built target rdma_colln" <(cd $HOME/loom-experiments/perf_rdma_landing/build_hp && timeout 300 nix-shell /scratch/harshanavkis/loom-proj/Coyote/shell.nix --run "make rdma_coll rdma_colln 2>&1") || { echo "HANDOVER: build failed"; exit 1; }
echo "HANDOVER: acked session starting $(date -u +%T)"
exec bash $HOME/loom-experiments/e5_ptdma/run_coll2_acked.sh > $HOME/loom-experiments/e5_ptdma/run_acked.log 2>&1
