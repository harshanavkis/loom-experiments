#!/usr/bin/env bash
# 2026-10-15 rerun (owner: "make sure the results are correct, run them again"): PTDMA -> Loom chunk sweep on the
# standard QDMA image, then the full RDMA comparison (perf_rdma image: host/V80 sources, host/V80 destinations, then
# the Loom image back + Loom program puts). V80s keep the standard image (V80_SETUP=-). One exclusive claim.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; E=/home/harshanavkis/loom-experiments/e1
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 150 amy rose || { echo "RERUN STOP: no claim"; exit 1; }
echo "RERUN 1 ptdma $(date +%T)"
bash $E/run_uwin_ptdma_chunks_20261012b.sh > $E/run_uwin_ptdma_chunks_20261015_rerun.log 2>&1; echo "RERUN 1 exit $?"
grep -E "^ptdma +64 MiB|STAYING|STOP" $E/run_uwin_ptdma_chunks_20261015_rerun.log
echo "RERUN 2 rdma $(date +%T)"
V80_SETUP=- bash $E/run_e1_rdma_20261015.sh > $E/run_e1_rdma_20261015_rerun.log 2>&1; echo "RERUN 2 exit $?"
grep -E " -> (host|v80) [0-9]+:|^-- |E1: " $E/run_e1_rdma_20261015_rerun.log | cut -c1-200
echo "RERUN DONE $(date +%T)"
