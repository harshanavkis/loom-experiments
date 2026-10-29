#!/usr/bin/env bash
# WINDOW-64 chain (2026-10-26 night, owner: "when the hardware is ready, run it and get numbers"): the images of
# build_oct26_w64 (Loom) and build_oct26_rdma_w64 (perf_rdma), both with rdma_flow's window 64 and the HLS retransmitter's
# 6-bit slots (Coyote DESIGN.md 18), staged by tmux waitw64 as loom-switch-w64 / perf_rdma-w64. One after the other, each to
# its DONE, every prototype figure's runs on the new image pair (the 10-25/26 scripts with LOOM_IMG / RDMA_IMG):
#   1. regress.sh 3GLPRCS on the Loom image vs read build 3 (regress/20261026_loom-switch-reads3_r3)   STOP on failure
#   2. Fig 8 (c) reads: e2/run_reads_20261026b.sh (Loom with / without read-ahead, CPU loads, RDMA READ)
#   3. Fig 8 (a, b): e5_ptdma/run_fig9stage_20261025.sh (latency + throughput, Loom and RDMA registered / CPU-staged)
#   4. Fig 8 (c) RDMA 256 B READs: e2/run_rdchunk_20261026.sh
#   5. Fig 8 (d) breakdown: e2/run_breakdown_20261025.sh
#   6. Fig 9 Loom: e5_ptdma/run_lstep_20261025.sh (2 and 3 ranks)
#   7. Fig 9 RDMA, 2 ranks: e5_ptdma/run_coll2fid_20261025.sh PARTS=rdma
#   8. Fig 9 RDMA, 3 ranks: e5_ptdma/run_coll3.sh PARTS=rdma (as run_fid3_20261025.sh step 2)
# Before every step: wait (hours if need be) until amy and rose answer over ssh (the agent is forwarded from the owner's
# laptop; a sleeping laptop pauses the chain instead of failing it); a step that fails is retried once after that.
# hosthog off (NO_HOG); ports as in each script (below 32768).
#   tmux new-session -d -s chainw64 "bash /home/harshanavkis/loom-experiments/chain_w64_20261026.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_w64_20261026.log"
set -u
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams
export LOOM_HOG="off (NO_HOG)"
export LOOM_IMG=$B/loom-switch-w64/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-w64/hw/bitstreams/cyt_top.bit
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

# 0. both images staged
until [ -f $LOOM_IMG ] && [ -f $RDMA_IMG ]; do
    if ! tmux has-session -t waitw64 2>/dev/null && { [ ! -f $LOOM_IMG ] || [ ! -f $RDMA_IMG ]; }; then
        echo "CHAIN FAILED: the waiter ended without both images $(date -Is)"; exit 1; fi
    sleep 120
done
echo "CHAIN images: $(md5sum < $LOOM_IMG | cut -c1-8) loom, $(md5sum < $RDMA_IMG | cut -c1-8) rdma $(date -Is)"

# 1. regression (stop if the Loom image fails it)
regress_w64() {   # a fresh output dir per attempt
    COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv bash $C/examples/loom_switch/regress.sh \
        $X/regress/$(date -u +%Y%m%d_%H%M)_loom-switch-w64 --setup $LOOM_IMG none
}
step regress 'REGRESS DONE' $X/regress/regress_w64.log regress_w64 || { echo "CHAIN STOP: regression did not finish"; exit 1; }
grep -E 'metric\(s\) to CHECK|FAIL' $X/regress/regress_w64.log | tail -5
grep -qE ' FAIL' $X/regress/regress_w64.log && { echo "CHAIN STOP: regression has failures"; exit 1; }

# 2.-8. the figures' runs
step reads 'READS DONE' $X/e2/run_reads_w64.log bash $X/e2/run_reads_20261026b.sh
step fig8ab 'FIG9S DONE' $X/e5_ptdma/run_fig9s_w64.log env TAG=w64 bash $X/e5_ptdma/run_fig9stage_20261025.sh
step rdchunk 'RDCHUNK DONE' $X/e2/run_rdchunk_w64.log bash $X/e2/run_rdchunk_20261026.sh
step breakdown 'BREAKDOWN DONE' $X/e2/run_breakdown_w64.log bash $X/e2/run_breakdown_20261025.sh
step lstep 'LSTEP DONE' $X/e5_ptdma/run_lstep_w64.log bash $X/e5_ptdma/run_lstep_20261025.sh
step coll2rdma 'COLL2F DONE' $X/e5_ptdma/run_coll2f_w64.log env PARTS=rdma RVARS="hoststepf hoststagedstepf" bash $X/e5_ptdma/run_coll2fid_20261025.sh
step coll3rdma 'COLL3 DONE' $X/e5_ptdma/run_coll3_w64.log env PARTS=rdma RVARS="hoststepf hoststagedstepf" PERPOINT=1 COLLS="ag a2a rs ar_ring bc" bash $X/e5_ptdma/run_coll3.sh
echo "CHAIN DONE $(date -Is)"
