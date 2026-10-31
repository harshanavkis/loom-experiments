#!/usr/bin/env bash
# chain_f6m2_20261030.sh (2026-10-30 12:58, owner away: "if the bitstream is ready test them out and make sure the issues we
# reproduced with 2 ranks are gone"). Replaces chain_f6x / chain_f6m (both only waiting, killed): perf_rdma-f6x is strictly
# worse than perf_rdma-f6m (retransmission buffer still aliased; post-route WNS -1.32 vs -0.46), so it is tested only if
# perf_rdma-f6m has no image. Tests whichever f6m image stages first (the switch first if both are there):
#   loom-switch-f6m: regress.sh (COMPARE = the rxq8k regression), csrs 207/208/137 + nstats, run_lreset3_20261030.sh
#   perf_rdma-f6m:   run_qpw32_20261029.sh (8/16 QPs both ways, 1 GiB per direction, 8 rounds), run_rolesw_20261029.sh
# Two ranks only (amy + rose).
#   tmux new-session -d -s chainf6m2 "bash /home/harshanavkis/loom-experiments/chain_f6m2_20261030.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_f6m2_20261030.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote
B=/home/harshanavkis/coyote-bitstreams
SW_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit
RD_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
RX_IMG=$B/perf_rdma-f6x/hw/bitstreams/cyt_top.bit
ended() { grep -qE 'staged:|NO IMAGE' $X/$1.log 2>/dev/null; }
info() { grep -E 'ended|post-route|image:|staged:|NO IMAGE' $X/$1.log | cut -c1-200; }
run_sw() {
    info wait_switch_f6m
    grep -q 'staged:' $X/wait_switch_f6m.log && [ -f $SW_IMG ] || { echo "   no loom-switch-f6m image"; return; }
    local O=$X/regress/20261030_loom-switch-f6m
    echo "== $(date -u +%T) regress.sh on loom-switch-f6m -> $O"
    (cd $C && COMPARE=$X/regress/20261030_loom-switch-rxq8k/metrics.tsv examples/loom_switch/regress.sh $O --setup $SW_IMG none) 2>&1 | tee $X/regress/regress_f6m_20261030.log
    for h in amy rose; do echo "csrs $h: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $C/examples/loom_switch/sw/build && sudo ./csrs 207 208 137" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')"; done
    for h in amy rose; do echo "nstats $h: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(PSN|Retrans|STRM)' | tr '\n' ' ')"; done
    echo "== $(date -u +%T) 2-rank Loom repro (run_lreset3_20261030.sh)"
    LOOM_IMG=$SW_IMG bash $X/e5_ptdma/run_lreset3_20261030.sh 2>&1 | tee $X/e5_ptdma/run_lreset3_20261030.log
}
run_rd() {
    local img=$RD_IMG tag=f6m
    info wait_rdma_f6m
    if ! { grep -q 'staged:' $X/wait_rdma_f6m.log && [ -f $RD_IMG ]; }; then
        echo "   no perf_rdma-f6m image -> fallback perf_rdma-f6x"
        until ended wait_rdma_f6x; do sleep 60; done; info wait_rdma_f6x
        grep -q 'staged:' $X/wait_rdma_f6x.log && [ -f $RX_IMG ] || { echo "   no perf_rdma-f6x image either"; return; }
        img=$RX_IMG; tag=f6x
    fi
    echo "== $(date -u +%T) RDMA hunt on perf_rdma-$tag (run_qpw32_20261029.sh, PTS 8b 16b, REPMUL 16, ROUNDS 8)"
    RDMA_IMG=$img PTS="8b 16b" REPMUL=16 ROUNDS=8 bash $X/bidir/run_qpw32_20261029.sh 2>&1 | tee $X/bidir/run_qpw32_${tag}_20261030.log
    echo "== $(date -u +%T) role swap on perf_rdma-$tag (run_rolesw_20261029.sh)"
    RDMA_IMG=$img bash $X/bidir/run_rolesw_20261029.sh 2>&1 | tee $X/bidir/run_rolesw_${tag}_20261030.log
}
echo "== $(date -u +%T) waiting for loom-switch-f6m / perf_rdma-f6m"
ds=0; dr=0
while [ $ds = 0 ] || [ $dr = 0 ]; do
    if [ $ds = 0 ] && ended wait_switch_f6m; then run_sw; ds=1; continue; fi
    if [ $dr = 0 ] && ended wait_rdma_f6m; then run_rd; dr=1; continue; fi
    sleep 60
done
echo "CHAINF6M2 DONE $(date -u +%T)"
