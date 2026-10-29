#!/usr/bin/env bash
# 2026-10-27 night: the window-64 RDMA image (perf_rdma-w64, timing clean apart from the locked static) on the hardware,
# RDMA only, while the Loom image is rebuilt (loom-switch-w64 froze rose at 01:36: its network stack failed timing by up to
# 1.0 ns at 46,890 endpoints). Tells (a) whether the window-64 RoCE stack runs on the cards, (b) whether RDMA's Fig 8
# numbers move. One after the other, each to its DONE; the cards end on the standard Loom image (each script's setup back).
#   1. e5_ptdma/run_fig9stage_20261025.sh PARTS=rdma TAG=w64rdma   (Fig 8 a, b: RDMA registered + CPU-staged)
#   2. e2/run_rdchunk_20261026.sh                                    (Fig 8 c: READ and 256 B READs)
#   tmux new-session -d -s chainrw64 "bash /home/harshanavkis/loom-experiments/chain_rdma_w64_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_rdma_w64_20261027.log"
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_HOG="off (NO_HOG)"
export RDMA_IMG=$B/perf_rdma-w64/hw/bitstreams/cyt_top.bit
echo "CHAIN start $(date -Is) rdma image $(md5sum < $RDMA_IMG | cut -c1-8)"
hosts_up() {
    local s n=0
    while :; do
        for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
            SSH_AUTH_SOCK=$s timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=10 -n amy.dos.cit.tum.de true 2>/dev/null &&
            SSH_AUTH_SOCK=$s timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=10 -n rose.dos.cit.tum.de true 2>/dev/null &&
            { export SSH_AUTH_SOCK=$s; return 0; }
        done
        [ $n = 0 ] && echo "CHAIN waiting for ssh to amy/rose $(date -Is)"
        n=$((n + 1)); sleep 120
    done
}
hosts_up; echo "CHAIN fig8ab-rdma start $(date -Is)"
PARTS=rdma TAG=w64rdma bash $X/e5_ptdma/run_fig9stage_20261025.sh > $X/e5_ptdma/run_fig9s_w64rdma.log 2>&1
grep -E 'FIG9S (DONE|FAILED)' $X/e5_ptdma/run_fig9s_w64rdma.log | tail -1
hosts_up; echo "CHAIN rdchunk start $(date -Is)"
bash $X/e2/run_rdchunk_20261026.sh > $X/e2/run_rdchunk_w64.log 2>&1
grep -E 'RDCHUNK (DONE|FAILED)' $X/e2/run_rdchunk_w64.log | tail -1
echo "CHAIN DONE $(date -Is)"
