#!/usr/bin/env bash
# WINDOW-64 FIGURES (2026-10-27, owner: "if the performance is not too bad, we should just move on and update the plots"):
# every prototype figure's runs on loom-switch-w64x (fresh layout, ExtraTimingOpt + post-route physopt, WNS -0.682) and
# perf_rdma-w64. Starts after the w64x regression (tmux regw64x) ends; stops if it failed or a host froze. The RDMA side of
# Fig 8 (a, b) and the RDMA READs (+ 256 B) ran on perf_rdma-w64 at 10:16 (e5_ptdma/*_fig9s_w64rdma, e2/*_rdchunk); get_bench
# defaults to read-ahead start depth 16 (owner 2026-10-27). Copy of chain_w64_20261026.sh (same hosts_up / step logic).
#   tmux new-session -d -s chainfig "bash /home/harshanavkis/loom-experiments/chain_w64x_figs_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_w64x_figs_20261027.log"
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
export LOOM_HOG="off (NO_HOG)"
export LOOM_IMG=$B/loom-switch-w64x/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-w64/hw/bitstreams/cyt_top.bit
echo "CHAIN start $(date -Is)"

hosts_up() {   # find a live agent socket that reaches amy and rose; wait until there is one
    local s n=0
    while :; do
        for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
            SSH_AUTH_SOCK=$s timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=10 -n amy.dos.cit.tum.de true 2>/dev/null &&
            SSH_AUTH_SOCK=$s timeout 20 ssh -o BatchMode=yes -o ConnectTimeout=10 -n rose.dos.cit.tum.de true 2>/dev/null &&
            { export SSH_AUTH_SOCK=$s; [ $n -gt 0 ] && echo "CHAIN hosts reachable again $(date -Is)"; return 0; }
        done
        [ $n = 0 ] && echo "CHAIN waiting for ssh to amy/rose (no live agent) $(date -Is)"
        n=$((n + 1)); sleep 120
    done
}
step() {   # <name> <done pattern> <log> <command...>: run, retry once after the hosts answer again
    local name=$1 pat=$2 log=$3; shift 3
    for att in 1 2; do
        hosts_up
        echo "CHAIN $name start (attempt $att) $(date -Is)"
        "$@" > $log 2>&1
        if grep -qE "$pat" $log; then echo "CHAIN $name done $(date -Is)"; return 0; fi
        echo "CHAIN $name FAILED (attempt $att) $(date -Is): $(grep -E 'FAILED|FAIL|WARN' $log | tail -2 | tr '\n' '|')"
    done
    return 1
}

# 0. the w64x regression: wait for it, stop on a failure
until grep -q REGRESS_EXIT $X/regress/regress_w64x.log 2>/dev/null; do
    tmux has-session -t regw64x 2>/dev/null || { grep -q REGRESS_EXIT $X/regress/regress_w64x.log || { echo "CHAIN STOP: regression gone without finishing"; exit 1; }; }
    sleep 60
done
grep -q 'REGRESS DONE' $X/regress/regress_w64x.log || { echo "CHAIN STOP: regression did not finish"; exit 1; }
grep -qE ' FAIL' $X/regress/regress_w64x.log && { echo "CHAIN STOP: regression has failures"; grep -E ' FAIL' $X/regress/regress_w64x.log | head -5; exit 1; }
echo "CHAIN regression passed $(date -Is)"; grep -E 'metric\(s\) to CHECK' $X/regress/regress_w64x.log

# 2.-8. the figures' runs
step reads 'READS DONE' $X/e2/run_reads_w64x.log bash $X/e2/run_reads_20261026b.sh
step fig8ab 'FIG9S DONE' $X/e5_ptdma/run_fig9s_w64x.log env PARTS=loom TAG=w64x bash $X/e5_ptdma/run_fig9stage_20261025.sh
step breakdown 'BREAKDOWN DONE' $X/e2/run_breakdown_w64x.log bash $X/e2/run_breakdown_20261025.sh
step lstep 'LSTEP DONE' $X/e5_ptdma/run_lstep_w64x.log bash $X/e5_ptdma/run_lstep_20261025.sh
step coll2rdma 'COLL2F DONE' $X/e5_ptdma/run_coll2f_w64x.log env PARTS=rdma RVARS="hoststepf hoststagedstepf" bash $X/e5_ptdma/run_coll2fid_20261025.sh
step coll3rdma 'COLL3 DONE' $X/e5_ptdma/run_coll3_w64x.log env PARTS=rdma RVARS="hoststepf hoststagedstepf" PERPOINT=1 COLLS="ag a2a rs ar_ring bc" bash $X/e5_ptdma/run_coll3.sh
echo "CHAIN DONE $(date -Is)"
