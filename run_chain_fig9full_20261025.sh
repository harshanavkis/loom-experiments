#!/usr/bin/env bash
# 2026-10-25 (owner: everything on the new image pair, flag in the last data): after chain2 (Fig 9 smoke + 2-rank E5) printed
# CHAIN DONE and the smoke was reviewed (~/loom-experiments/FIG9_GO created by hand), on loom-switch-stamp / perf_rdma-stamp-noila:
# (1) the full Fig 9 (run_fig9stage_20261025.sh), (2) the 9b breakdown (e2/run_breakdown_20261025.sh), (3) the reads
# (e2/run_reads_20261025b.sh).
X=/home/harshanavkis/loom-experiments
echo "CHAIN3 waiting for chain2 CHAIN DONE and FIG9_GO $(date -Is)"
until grep -q 'CHAIN DONE' $X/run_chain_fig9smoke_coll2f_20261025.log 2>/dev/null && [ -f $X/FIG9_GO ]; do sleep 30; done
sleep 60
tmux has-session -t chain2 2>/dev/null && { echo "CHAIN3 STOP: tmux chain2 still exists $(date -Is)"; exit 1; }
echo "CHAIN3 start fig9 full $(date -Is)"
bash $X/e5_ptdma/run_fig9stage_20261025.sh > $X/e5_ptdma/run_fig9full.log 2>&1
grep -E 'FIG9S|WARN|LOSS' $X/e5_ptdma/run_fig9full.log | tail -6
echo "CHAIN3 start breakdown $(date -Is)"
bash $X/e2/run_breakdown_20261025.sh > $X/e2/run_breakdown_20261025.log 2>&1
grep -E 'BREAKDOWN' $X/e2/run_breakdown_20261025.log | tail -3
echo "CHAIN3 start reads $(date -Is)"
bash $X/e2/run_reads_20261025b.sh > $X/e2/run_reads_b.log 2>&1
grep -E 'READS' $X/e2/run_reads_b.log | tail -3
rm -f $X/FIG9_GO
echo "CHAIN3 DONE $(date -Is)"
