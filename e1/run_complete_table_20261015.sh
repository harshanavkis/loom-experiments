#!/usr/bin/env bash
# 2026-10-15: fill the missing cells of the push vs pull table (V80->V80 Loom | V80->V80 RDMA | host->host PTDMA->Loom |
# host->host RDMA), under one hosthog claim:
#  1. PTDMA -> Loom chunks 4K/16K/256K/16M/64M (16M/64M run as 4 MiB descriptors: ptdma_bw's host pieces cap them),
#     its first setup also puts the standard V80 image back (anubhav reprogrammed both V80s at 13:49/13:53);
#  2. RDMA (images.sh U280_RDMA, the table's image) at 7 KiB for all four src/dst pairs (64 MiB - 2 KiB per run),
#     then the Loom image back and regress step 7 (Loom program puts; ce_remote takes only 4 KiB multiples, no 7 KiB).
#   tmux: bash ~/loom-experiments/e1/run_complete_table_20261015.sh 2>&1 | tee ~/loom-experiments/e1/run_complete_table_20261015.log
E=/home/harshanavkis/loom-experiments/e1; C=/scratch/harshanavkis/loom-proj/Coyote
source /home/harshanavkis/loom-experiments/images.sh
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 90 amy rose || exit 1

echo "== $(date +%T) 1. PTDMA -> Loom, missing chunk sizes"
V80_START=$V80_LOOM CHUNKS="4096 16384 262144 16777216 67108864" bash $E/run_uwin_ptdma_chunks_20261012b.sh
rc=$?; [ $rc = 0 ] || { echo "COMPLETE TABLE: PTDMA part failed (exit $rc), stopping"; exit 1; }

echo "== $(date +%T) 2. RDMA at 7 KiB (U280_RDMA $U280_RDMA), then Loom step 7"
MSGS=7168 V80_SETUP=- TAG=rdma7k_vs_qdma bash $E/run_e1_rdma_20261015.sh
echo "COMPLETE TABLE: done $(date -Is)"
