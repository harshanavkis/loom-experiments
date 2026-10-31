#!/usr/bin/env bash
# chain_f6m_20261030.sh (2026-10-30 12:05, owner away: "if the bitstream is ready test them out and make sure the issues we
# reproduced with 2 ranks are gone"): the f6m pair = rxq8k + HLS F1-F6 + RDMA_MEM_SHIFT 0 (retransmissions resend the right
# packet). Waits until tmux chainf6x (perf_rdma-f6x tests) has released amy + rose, then per image as it stages:
#   loom-switch-f6m: full regress.sh (COMPARE = the rxq8k regression), csrs 207/208/137, then run_lreset3_20261030.sh (the
#     2-rank Loom cases that reset both hosts, first traffic after a fresh setup, A B A A B A A B A, switch counters per point)
#   perf_rdma-f6m: the 2-host RDMA hunt (run_qpw32_20261029.sh, 8/16 QPs both ways, 1 GiB per direction, 8 rounds)
# Two ranks only (amy + rose).
#   tmux new-session -d -s chainf6m "bash /home/harshanavkis/loom-experiments/chain_f6m_20261030.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_f6m_20261030.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote
B=/home/harshanavkis/coyote-bitstreams
SW_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit
RD_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
staged() { until grep -qE 'staged:|NO IMAGE' $X/$1.log 2>/dev/null; do sleep 60; done; grep -E 'ended|post-route|image:|staged:|NO IMAGE' $X/$1.log; grep -q 'staged:' $X/$1.log; }
hosts_free() { local w=0; while tmux has-session -t chainf6x 2>/dev/null; do [ $w = 0 ] && echo "   (waiting for tmux chainf6x to finish)"; w=1; sleep 60; done; }
echo "== $(date -u +%T) waiting for loom-switch-f6m"
if staged wait_switch_f6m && [ -f $SW_IMG ]; then
    hosts_free
    O=$X/regress/20261030_loom-switch-f6m
    echo "== $(date -u +%T) regress.sh on loom-switch-f6m -> $O"
    (cd $C && COMPARE=$X/regress/20261030_loom-switch-rxq8k/metrics.tsv examples/loom_switch/regress.sh $O --setup $SW_IMG none) 2>&1 | tee $X/regress/regress_f6m_20261030.log
    for h in amy rose; do echo "csrs $h: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $C/examples/loom_switch/sw/build && sudo ./csrs 207 208 137" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')"; done
    for h in amy rose; do echo "nstats $h: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(PSN|Retrans|STRM)' | tr '\n' ' ')"; done
    echo "== $(date -u +%T) 2-rank Loom repro (run_lreset3_20261030.sh)"
    LOOM_IMG=$SW_IMG bash $X/e5_ptdma/run_lreset3_20261030.sh 2>&1 | tee $X/e5_ptdma/run_lreset3_20261030.log
else echo "   no loom-switch-f6m image"; fi
echo "== $(date -u +%T) waiting for perf_rdma-f6m"
if staged wait_rdma_f6m && [ -f $RD_IMG ]; then
    hosts_free
    echo "== $(date -u +%T) RDMA hunt on perf_rdma-f6m (run_qpw32_20261029.sh, PTS 8b 16b, REPMUL 16, ROUNDS 8)"
    RDMA_IMG=$RD_IMG PTS="8b 16b" REPMUL=16 ROUNDS=8 bash $X/bidir/run_qpw32_20261029.sh 2>&1 | tee $X/bidir/run_qpw32_f6m_20261030.log
else echo "   no perf_rdma-f6m image"; fi
echo "CHAINF6M DONE $(date -u +%T)"
