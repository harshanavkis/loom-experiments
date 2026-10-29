#!/usr/bin/env bash
# Why is RDMA's 16 MiB all-gather slow (E5: 8.4 GB/s each way) when its U280s carry 11.3 GB/s both ways (20261020_0731_bidir)?
# (owner 2026-10-20: focus on this). RDMA image only, host memory, controlled environment (as run_bidir_session.sh).
#   D1 rdma_coll ag 16 MiB --host --acked --trace   (per iteration: posted / completions back / peer flag)
#   D2 rdma_coll ag 16 MiB --host --trace           (no acks)
#   D3 rdma_coll ag 16 MiB --host --acked --iters 1 (one iteration per run: not back to back), 11 runs
#   D4 bidir_rdma both 16 MiB --wait 1 --ack 1 --gap-ms 0  (back to back)
#   D5 bidir_rdma both 16 MiB --wait 0 --ack 0 --gap-ms 50 (no completions, no acks)
# A failed point -> fresh RDMA setup, one retry. Back to the Loom image at the end.
#   bash ~/loom-experiments/e5_ptdma/run_rdma_diag.sh   (on clara, in tmux) -> e5_ptdma/<time>_rdiag/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rdiag; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 90 amy rose || { echo "RDIAG FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RDIAG FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RDIAG FAILED: bench_env on $h"; exit 1; }
done
md5sum $T/rdma_coll $T/bidir_rdma $U280_RDMA $BENV | tee $OUT/binaries.md5
setup() {
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
PORT=37000
pt() {   # <tag> <server args> <client args> <pass regex> <client delay>
    PORT=$((PORT + 10)); local L=$OUT/$1
    on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N $2 --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $5
    on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N $3 --port $PORT" > $L.r1.log 2>&1
    wait $sp
    grep -qE "$4" $L.r0.log && grep -qE "$4" $L.r1.log && ! grep -qE '^FAIL|BIDIR FAIL' $L.r0.log $L.r1.log
}
run() {   # <tag> <server args> <client args> <pass regex> <client delay>
    local att
    for att in 1 2; do
        pt "$1$([ $att = 2 ] && echo _retry)" "$2" "$3" "$4" "$5" && { echo "$1: PASS"; return 0; }
        echo "$1: FAIL (attempt $att)"; setup $U280_RDMA rdma_after_$1_$att || return 1
    done
}
echo "== $(date -u +%T) RDMA image"
setup $U280_RDMA rdma || { echo "RDIAG FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
# D0 (2026-10-20, after amy's reset): a known-good point first (bidir_rdma one way, 1 MiB, passed 07:35); if it fails, stop
# at once: no setup cycling (the failing re-setups preceded amy's reset)
PORT=$((PORT + 10))
pt D0_sanity_oneway_1M "./bidir_rdma --server --size 1048576 --msg 1048576 --reps 5 --send 1 --peer-sends 0 --wait 1 --ack 1" \
   "./bidir_rdma --client 131.159.102.20 --size 1048576 --msg 1048576 --reps 5 --send 0 --peer-sends 1 --wait 1 --ack 1" 'BIDIR DONE' 4 \
   && echo "D0_sanity_oneway_1M: PASS" || { echo "D0_sanity_oneway_1M: FAIL -> stopping"; echo "RDIAG FAILED: RDMA does not work at all"; exit 1; }
CA="--coll ag --size $S --host"
run D1_ag_acked_trace "./rdma_coll --server $CA --acked --trace --runs 4" "./rdma_coll --client 131.159.102.20 $CA --acked --trace --runs 4" 'RDMA COLL PASS' 20
run D2_ag_noack_trace "./rdma_coll --server $CA --trace --runs 4" "./rdma_coll --client 131.159.102.20 $CA --trace --runs 4" 'RDMA COLL PASS' 20
run D3_ag_acked_iter1 "./rdma_coll --server $CA --acked --iters 1 --runs 11" "./rdma_coll --client 131.159.102.20 $CA --acked --iters 1 --runs 11" 'RDMA COLL PASS' 20
BA="--size $S --msg $S --reps 11 --send 1 --peer-sends 1"
run D4_bidir_ack_gap0 "./bidir_rdma --server $BA --wait 1 --ack 1 --gap-ms 0" "./bidir_rdma --client 131.159.102.20 $BA --wait 1 --ack 1 --gap-ms 0" 'BIDIR DONE' 4
run D5_bidir_noack "./bidir_rdma --server $BA --wait 0 --ack 0 --gap-ms 50" "./bidir_rdma --client 131.159.102.20 $BA --wait 0 --ack 0 --gap-ms 50" 'BIDIR DONE' 4
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RDIAG WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-1h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "RDIAG DONE $(date -Is) $OUT"
