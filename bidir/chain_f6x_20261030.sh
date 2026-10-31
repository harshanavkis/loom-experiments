#!/usr/bin/env bash
# chain_f6x_20261030.sh (2026-10-30 ~11:55, owner away 2.5 h: "if the bitstream is ready test them out and make sure the
# issues we reproduced with 2 ranks are gone"): wait for perf_rdma-f6x to stage, then (1) the 2-host RDMA hunt that froze
# 3/16 on perf_rdma-w32 (bidir/20261029_1647_qpw32: 8/16 QPs both ways, 1 GiB per direction, 8 rounds), (2) the role-swap
# test for rose's slow sends. f6x = rxq8k + HLS F1-F6, retransmission buffer still at RDMA_MEM_SHIFT 27 (a retransmission
# would land wrong data; the hunt fails any point with a retransmission anyway). Two ranks, window 32 (allowed).
#   tmux new-session -d -s chainf6x "bash /home/harshanavkis/loom-experiments/bidir/chain_f6x_20261030.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/chain_f6x_20261030.log"
set -u
X=/home/harshanavkis/loom-experiments
IMG=/home/harshanavkis/coyote-bitstreams/perf_rdma-f6x/hw/bitstreams/cyt_top.bit
echo "== $(date -u +%T) waiting for perf_rdma-f6x"
until grep -qE 'staged:|NO IMAGE' $X/wait_rdma_f6x.log 2>/dev/null; do sleep 60; done
grep -E 'ended|post-route|image:|staged:|NO IMAGE' $X/wait_rdma_f6x.log
grep -q 'staged:' $X/wait_rdma_f6x.log && [ -f $IMG ] || { echo "CHAINF6X FAILED: no image"; exit 1; }
echo "== $(date -u +%T) hunt (run_qpw32_20261029.sh, PTS 8b 16b, REPMUL 16, ROUNDS 8)"
RDMA_IMG=$IMG PTS="8b 16b" REPMUL=16 ROUNDS=8 bash $X/bidir/run_qpw32_20261029.sh 2>&1 | tee $X/bidir/run_qpw32_f6x_20261030.log
echo "== $(date -u +%T) role swap (run_rolesw_20261029.sh)"
RDMA_IMG=$IMG bash $X/bidir/run_rolesw_20261029.sh 2>&1 | tee $X/bidir/run_rolesw_f6x_20261030.log
echo "CHAINF6X DONE $(date -u +%T)"
