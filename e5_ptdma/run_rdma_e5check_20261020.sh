#!/usr/bin/env bash
# Why does RDMA's E5 run at ~8.45 GB/s each way in a whole session (E5 rerun 20261020_1616: ag 16 MiB 1984 us) when the 08:49
# diag D1 got ~1530 us? Hypothesis: a loss on the session's first both-ways transfer leaves the shell's ACK window (rdma_flow)
# short for the rest of that setup. Same binary as the E5 rerun (rdma_coll 53b8ce8f), same args (--host --acked --runs 11).
#   Phase 1 (E5 as it ran): fresh setup; ag 1 KiB -> ag 1 MiB -> ag 16 MiB
#   Phase 2 (clean start): fresh setup; one-way warm-up both directions (bidir_rdma 16 MiB x3); ag 16 MiB -> 1 KiB -> 1 MiB -> 16 MiB
# nstats (cumulative since that setup) after every point. A failed point stops the session.
#   tmux new-session -d -s re5 "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_e5check_20261020.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_rdma_e5check.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ALL="amy rose"; S=16777216
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_re5check; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 60 amy rose || { echo "RE5 FAILED: hosthog"; exit 1; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll[^ ]*|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "RE5 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RE5 FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do   # huge pages: the boot value (owner 2026-10-20 authorised setting it)
    r=$(timeout 600 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "[ \$(cat /proc/sys/vm/nr_hugepages) = 768000 ] || sudo sysctl -qw vm.nr_hugepages=768000; cat /proc/sys/vm/nr_hugepages")
    echo "hugepages $h: $r" | tee -a $OUT/state.log
    [ "$r" = 768000 ] || { echo "RE5 FAILED: huge pages on $h: $r"; exit 1; }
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
RC=./rdma_coll.pre_window_20261020     # md5 53b8ce8f = the E5 rerun's and D1's binary
md5sum $T/rdma_coll.pre_window_20261020 | tee -a $OUT/binaries.md5
ag() {   # <tag> <size>
    pt $1 "$RC --server --coll ag --size $2 --host --acked --runs 11" "$RC --client 131.159.102.20 --coll ag --size $2 --host --acked --runs 11" 'RDMA COLL PASS' 20
    local rc=$?; echo "$1: $(grep -hE '(server|client) ag [0-9]+ B' $OUT/$1.r0.log $OUT/$1.r1.log | sed 's/(us per collective, //' | tr '\n' ' ')"; nst $1; return $rc
}
ow() {   # <tag> <amy sends> <rose sends>: bidir_rdma 16 MiB x3
    local a="--size $S --msg $S --reps 3 --gap-ms 50 --wait 1 --ack 1"
    pt $1 "./bidir_rdma --server $a --send $2 --peer-sends $3" "./bidir_rdma --client 131.159.102.20 $a --send $3 --peer-sends $2" 'BIDIR DONE' 4
    local rc=$?; nst $1; return $rc
}
for phase in 1 2; do
    echo "== $(date -u +%T) phase $phase: RDMA setup"
    setup $U280_RDMA rdma_p$phase || { echo "RE5 FAILED: RDMA setup phase $phase"; exit 1; }
    nst p${phase}_setup
    if [ $phase = 1 ]; then pts="ag 1024 ag 1048576 ag 16777216"
    else
        ow p2_warm_amy 1 0 || { echo "RE5 FAILED: p2_warm_amy"; exit 1; }
        ow p2_warm_rose 0 1 || { echo "RE5 FAILED: p2_warm_rose"; exit 1; }
        pts="ag 16777216 ag 1024 ag 1048576 ag 16777216"
    fi
    set -- $pts; k=0
    while [ $# -gt 0 ]; do
        k=$((k + 1)); tag=p${phase}_${k}_ag_$2
        echo "== $(date -u +%T) $tag"
        ag $tag $2 || { echo "RE5 FAILED: $tag (stopping)"; exit 1; }
        shift 2
    done
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RE5 WARN: setup back failed"
echo "RE5 DONE $(date -Is) $OUT"
