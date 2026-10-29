#!/usr/bin/env bash
# Do RDMA's late completions and wedges reproduce on the existing image (perf_rdma-qdma, $U280_RDMA)? Owner 2026-10-20 evening
# (after dropping the pacer): run only the missing checks, one session:
#   B16  bidir_rdma both ways, 16 MiB, --reps 11 --gap-ms 50 --wait 1 --ack 1   (this morning's config, 20261020_0731_bidir)
#   A16  rdma_coll ag 16 MiB --host --acked --runs 11                            (Fig 10's RDMA variant)
#   B64  bidir_rdma both ways, 64 MiB, same flags
# A failed point gets ONE fresh RDMA setup and one retry; a second failure stops the session (owner rule). Every bidir run's
# completion time is printed next to its data time (late completions). nstats after every point (cumulative since setup). hosthog + bench_env + huge pages 768000, V80 none.
#   tmux new-session -d -s rcheck "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_check_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_check.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rcheck; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 60 amy rose || { echo "RCHECK FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RCHECK FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RCHECK FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do   # huge pages: the boot value (owner 2026-10-20 authorised setting it)
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages")
    echo "hugepages $h: $r" | tee -a $OUT/state.log
    [ "$r" = 768000 ] || { echo "RCHECK FAILED: huge pages on $h: $r"; exit 1; }
done
for h in $ALL; do on $h "echo \$(hostname): users \$(who | awk '{print \$1}' | sort -u | tr '\n' ' '); top CPU \$(ps -eo user,pcpu,comm --sort=-pcpu | sed -n 2,4p | tr -s ' ' | tr '\n' ';')" | tee -a $OUT/state.log; done
md5sum $T/rdma_coll $T/bidir_rdma $U280_RDMA $BENV | tee $OUT/binaries.md5
setup() {   # ONE attempt
    $C/scripts/fpga/setup_loom_hosts.sh $1 none amy rose > $OUT/setup_$2.log 2>&1
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ]
}
nst() {   # nstats after a point (owner 2026-10-20 evening: allowed)
    for h in $ALL; do echo "nstats $1 $h: $(on $h "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')"; done | tee -a $OUT/nstats.log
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
    B*) echo "$1: into amy GB/s $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r0.log | tr '\n' ' ')| into rose $(sed -nE 's/^ok +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\1/p' $L.r1.log | tr '\n' ' ')"
        echo "$1: amy completions us $(sed -nE 's/^.*out run [0-9]+: .* completions ([0-9.]+) us.*/\1/p' $L.r0.log | tr '\n' ' ')| rose $(sed -nE 's/^.*out run [0-9]+: .* completions ([0-9.]+) us.*/\1/p' $L.r1.log | tr '\n' ' ')"
        grep -hoE '^FAIL.*' $L.r0.log $L.r1.log | cut -c1-100 | head -3;;
    *)  echo "$1: $(grep -hE '(server|client) ag [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ')"
        grep -hoE '^FAIL.*' $L.r0.log $L.r1.log | cut -c1-100 | head -3;;
    esac
}
echo "== $(date -u +%T) RDMA image"
setup $U280_RDMA rdma || { echo "RCHECK FAILED: RDMA setup"; exit 1; }
run() {   # <point>
    local t=$1$([ ${2:-1} -gt 1 ] && echo _try$2)
    case $1 in
    B16|B64) local sz=$([ $1 = B16 ] && echo $S || echo 67108864)
             local a="--size $sz --msg $sz --reps 11 --gap-ms 50 --wait 1 --ack 1"
             pt $t "./bidir_rdma --server $a --send 1 --peer-sends 1" "./bidir_rdma --client 131.159.102.20 $a --send 1 --peer-sends 1" 'BIDIR DONE' 4 ;;
    A16) pt $t "./rdma_coll --server --coll ag --size $S --host --acked --runs 11" "./rdma_coll --client 131.159.102.20 --coll ag --size $S --host --acked --runs 11" 'RDMA COLL PASS' 20 ;;
    esac
    local rc=$?; summ $t; nst $t; return $rc
}
for p in B16 A16 B64; do
    echo "== $(date -u +%T) $p"
    run $p 1 && continue
    echo "RCHECK: $p failed once -> one fresh RDMA setup, one retry"
    setup $U280_RDMA rdma_after_$p || { echo "RCHECK FAILED: RDMA re-setup after $p"; exit 1; }
    run $p 2 || { echo "RCHECK FAILED: $p failed again after a fresh setup (stopping)"; exit 1; }
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RCHECK WARN: setup back failed"
echo "RCHECK DONE $(date -Is) $OUT"
