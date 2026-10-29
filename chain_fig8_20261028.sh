#!/usr/bin/env bash
# 2026-10-28 night (owner: "rerun the experiments since the servers are free ... use hosthog", "don't run 3 ranks in this
# session"): TWO-RANK runs only (amy + rose), on loom-switch-icrc (55c12dbb) and perf_rdma-w32 (d0db9959):
#   Fig 8 (same scripts and procedures as the 10-25/26/27 runs): reads (run_reads_20261026b.sh: Loom with / without
#   read-ahead, CPU loads, RDMA READ), RDMA one READ per 4 KiB (run_rdchunk4k_20261027.sh), E2 one message + E1 stream + E4
#   (run_fig9stage_20261028.sh = 10-25 script with ports from 21000), the 8 B breakdown (run_breakdown_20261028.sh, ports
#   from 24000); then Loom 2-rank rs + ar_ring with in-place reductions (run_redloom2_20261028.sh = run_redloom_20261028.sh
#   without its 3-rank warm-up, clara not set up). Every Loom block starts small and ascends.
# Hosthog: exclusive claim on amy, rose, clara for the whole chain (NO_HOG stays, so the scripts neither claim nor release),
# released on exit. Copy of chain_w64x_figs_20261027.sh's hosts_up / step logic (one retry after the hosts answer again).
#   tmux new-session -d -s fig8 "bash /home/harshanavkis/loom-experiments/chain_fig8_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_fig8_20261028.log"
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_HOG="off (NO_HOG)"
export LOOM_IMG=$B/loom-switch-icrc/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-w32/hw/bitstreams/cyt_top.bit
HOG="amy rose clara"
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
hog() {   # claim|release on every host of $HOG
    local h
    for h in $HOG; do
        if [ $1 = claim ]; then
            echo "hosthog $h: $(timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de 'sudo hosthog claim --exclusive 330min loom > /dev/null && sudo hosthog hog > /dev/null && echo claimed || echo CLAIM FAILED')"
        else
            echo "hosthog $h: $(timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de 'sudo hosthog release > /dev/null 2>&1 && echo released')"
        fi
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

hosts_up
hog claim
trap 'hog release; echo "CHAIN END $(date -Is)"' EXIT
step reads 'READS DONE' $X/e2/run_reads_icrc.log bash $X/e2/run_reads_20261026b.sh
step rdchunk4k 'RDCHUNK DONE' $X/e2/run_rdchunk4k_icrc.log bash $X/e2/run_rdchunk4k_20261027.sh
step fig8ab 'FIG9S DONE' $X/e5_ptdma/run_fig9s_icrc.log env TAG=icrc bash $X/e5_ptdma/run_fig9stage_20261028.sh
step breakdown 'BREAKDOWN DONE' $X/e2/run_breakdown_icrc.log bash $X/e2/run_breakdown_20261028.sh
step redloom2 'REDSHIFT DONE' $X/e5_ptdma/run_redloom2_icrc.log bash $X/e5_ptdma/run_redloom2_20261028.sh
echo "CHAIN DONE $(date -Is)"
