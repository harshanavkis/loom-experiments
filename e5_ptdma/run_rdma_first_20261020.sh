#!/usr/bin/env bash
# Is RDMA's packet loss a first-transfer effect or a bidirectional one? (owner 2026-10-20 ~19:10: "you can run the test")
# ONE RDMA setup (V80 none), then fresh bidir_rdma processes, 16 MiB x11 runs each (--gap-ms 50 --wait 1 --ack 1):
#   O1 one-way amy->rose, O2 one-way rose->amy, B1 both ways, B2 both ways; nstats (cumulative) after each.
# Any failed point stops the session (no re-setup). hosthog + bench_env + huge pages 768000.
#   tmux new-session -d -s rfirst "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_first_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_first.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_rfirst; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 45 amy rose || { echo "RFIRST FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RFIRST FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RFIRST FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do   # huge pages: the boot value (owner 2026-10-20 authorised setting it)
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages")
    echo "hugepages $h: $r" | tee -a $OUT/state.log
    [ "$r" = 768000 ] || { echo "RFIRST FAILED: huge pages on $h: $r"; exit 1; }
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
setup $U280_RDMA rdma || { echo "RFIRST FAILED: RDMA setup"; exit 1; }
pb() {   # <tag> <amy sends> <rose sends>
    local a="--size $S --msg $S --reps 11 --gap-ms 50 --wait 1 --ack 1"
    pt $1 "./bidir_rdma --server $a --send $2 --peer-sends $3" "./bidir_rdma --client 131.159.102.20 $a --send $3 --peer-sends $2" 'BIDIR DONE' 4
    local rc=$?; summ $1; nst $1; return $rc
}
nst setup
for p in "O1 1 0" "O2 0 1" "B1 1 1" "B2 1 1"; do
    set -- $p; echo "== $(date -u +%T) $1 (amy sends $2, rose sends $3)"
    pb $1 $2 $3 || { echo "RFIRST FAILED: $1 (stopping, no re-setup)"; exit 1; }
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RFIRST WARN: setup back failed"
echo "RFIRST DONE $(date -Is) $OUT"
