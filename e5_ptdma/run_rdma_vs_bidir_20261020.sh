#!/usr/bin/env bash
# Why does RDMA's 16 MiB all-gather move 8.5 GB/s each way (E5 rerun 20261020_1616) when bidir_rdma carried 11.3 GB/s both
# ways (20261020_0731_bidir)? Same session, same RDMA image, same state, interleaved (owner 2026-10-20: "yes you can run stuff"):
#   B   bidir_rdma both ways, 16 MiB, --reps 11 --gap-ms 50 --wait 1 --ack 1   (the 11.3 GB/s tool: one message each way per rep)
#   A   rdma_coll ag 16 MiB --host --acked --runs 11                            (Fig 10's RDMA variant, 10 steps back to back)
#   N   rdma_coll ag 16 MiB --host --runs 11                                    (same, no wait for completions)
# 3 rounds, order rotated. ONE RDMA setup; any failed point stops the session (no re-setup: owner rule). Huge pages checked
# (768000 = boot value; set if not). hosthog + bench_env; restored on exit; back to the Loom image only if nothing failed.
#   tmux new-session -d -s rvb "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_vs_bidir_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_vs_bidir.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rvb; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 45 amy rose || { echo "RVB FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RVB FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RVB FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do   # huge pages: the boot value (owner 2026-10-20 authorised setting it)
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages")
    echo "hugepages $h: $r" | tee -a $OUT/state.log
    [ "$r" = 768000 ] || { echo "RVB FAILED: huge pages on $h: $r"; exit 1; }
done
for h in $ALL; do on $h "echo \$(hostname): users \$(who | awk '{print \$1}' | sort -u | tr '\n' ' '); top CPU \$(ps -eo user,pcpu,comm --sort=-pcpu | sed -n 2,4p | tr -s ' ' | tr '\n' ';')" | tee -a $OUT/state.log; done
md5sum $T/rdma_coll $T/bidir_rdma $U280_RDMA $BENV | tee $OUT/binaries.md5
setup() {   # ONE attempt
    $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
PORT=38000
pt() {   # <tag> <server args> <client args> <pass regex> <client delay>
    PORT=$((PORT + 10)); local L=$OUT/$1
    on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N $2 --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $5
    on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N $3 --port $PORT" > $L.r1.log 2>&1
    wait $sp
    grep -qE "$4" $L.r0.log && grep -qE "$4" $L.r1.log && ! grep -qE '^FAIL|BIDIR FAIL' $L.r0.log $L.r1.log
}
summ() {   # <tag>
    local L=$OUT/$1
    case $1 in
    B*) echo "$1: into amy $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r0.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r1.log | tr '\n' ' ')";;
    *)  echo "$1: $(grep -hE '(server|client) ag [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ')";;
    esac
}
echo "== $(date -u +%T) RDMA image"
setup $U280_RDMA rdma || { echo "RVB FAILED: RDMA setup"; exit 1; }
FAILED=0
for round in 1 2 3; do
    case $round in 1) ord="B A N";; 2) ord="A N B";; 3) ord="N B A";; esac
    for v in $ord; do
        case $v in
        B) a="--size $S --msg $S --reps 11 --gap-ms 50 --wait 1 --ack 1"
           pt B_r$round "./bidir_rdma --server $a --send 1 --peer-sends 1" "./bidir_rdma --client 131.159.102.20 $a --send 1 --peer-sends 1" 'BIDIR DONE' 4 ;;
        A) pt A_r$round "./rdma_coll --server --coll ag --size $S --host --acked --runs 11" "./rdma_coll --client 131.159.102.20 --coll ag --size $S --host --acked --runs 11" 'RDMA COLL PASS' 20 ;;
        N) pt N_r$round "./rdma_coll --server --coll ag --size $S --host --runs 11" "./rdma_coll --client 131.159.102.20 --coll ag --size $S --host --runs 11" 'RDMA COLL PASS' 20 ;;
        esac
        rc=$?; summ ${v}_r$round
        [ $rc = 0 ] || { FAILED=1; echo "RVB FAILED: ${v}_r$round failed (no re-setup: stopping)"; exit 1; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RVB WARN: setup back failed"
echo "RVB DONE $(date -Is) $OUT"
