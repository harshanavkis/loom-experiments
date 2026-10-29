#!/usr/bin/env bash
# 2026-10-15: the table's 8 KiB row (owner: 8 KiB instead of 7, every tool takes 4 KiB multiples) + the V80 landing
# timing A/B, under one hosthog claim, standard images expected at the start:
#  1. Loom -> amy's V80: stamp | no-stamp (CPU, from the announce) | -> host, 4 KiB .. 64 MiB incl. 8 KiB;
#  2. PTDMA -> Loom chunk 8 KiB;  3. RDMA (images.sh U280_RDMA) at 8 KiB, all four pairs, then Loom back + step 7.
E=/home/harshanavkis/loom-experiments/e1; C=/scratch/harshanavkis/loom-proj/Coyote
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 75 amy rose || exit 1
echo "== $(date +%T) 1. Loom -> V80 timing A/B"
bash $E/run_v80_nostamp_ab_20261015.sh || { echo "8K+AB: A/B failed, stopping"; exit 1; }
echo "== $(date +%T) 2. PTDMA chunk 8 KiB"
CHUNKS=8192 bash $E/run_uwin_ptdma_chunks_20261012b.sh || { echo "8K+AB: PTDMA failed, stopping"; exit 1; }
echo "== $(date +%T) 3. RDMA at 8 KiB, then Loom step 7"
MSGS=8192 V80_SETUP=- TAG=rdma8k_vs_qdma bash $E/run_e1_rdma_20261015.sh
echo "8K+AB: done $(date -Is)"
