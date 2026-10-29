#!/usr/bin/env bash
# E5 at two ranks on the E810-C NICs (RDMA (pull) on a commodity NIC), amy = rank 0, rose = rank 1, host memory,
# rdma_coll_verbs (same steps as rdma_coll --host / ce_coll --engine ptdma). 2026-10-19, owner: "test with the e810 NICs".
# PARTS (default "up ping coll collack down"):
#   up       e810_link.sh up on both (amy 10.9.9.1, rose 10.9.9.3)
#   ping     ibv_rc_pingpong amy <-> rose (sanity)
#   coll     every collective and size, no ack (as rdma_coll)
#   collack  every collective and size, --acked
#   down     e810_link.sh down on both
#   bash ~/loom-experiments/e810/run_e810_coll2.sh     (on clara, in tmux)  -> e810/<time>/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote
source $C/scripts/fpga/hosthog_loom.sh
D=/home/harshanavkis/loom-experiments/e810; RC=/nix/store/1q3jgc9swnr2z1aahr6cq3l6jh8zx0rl-rdma-core-62.0/bin
# 2026-10-20: both E810s sit on NUMA node 0 (amy 61:00.0, rose 01:00.0): fixed node-0 cores, controlled environment
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 8-11 -m 0"
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
PARTS=${PARTS:-up ping coll collack down}
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
HOSTS=131.159.102.20,131.159.102.21
OUT=$D/$(date -u +%Y%m%d_%H%M); mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
hog_claim 150 amy rose || { echo "E810 RUN FAILED: hosthog"; exit 1; }
cleanup() {   # 2026-10-20: E810s down, environment restored and the claim released on any exit
    for h in amy rose; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./rdma_coll_verbs '"; done
    has down && for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "bash $D/e810_link.sh down" 2>&1 | sed "s/^/$h: /"; done
    for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "E810 RUN FAILED: interrupted"; exit 1' INT TERM
for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in amy rose; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "E810 RUN FAILED: bench_env on $h"; exit 1; }
done
md5sum $D/rdma_coll_verbs | tee $OUT/binaries.md5
if has up; then
    echo "== $(date -u +%T) E810 up"
    on amy "bash $D/e810_link.sh up 10.9.9.1/24" 2>&1 | tee $OUT/up_amy.log | sed 's/^/amy: /'
    on rose "bash $D/e810_link.sh up 10.9.9.3/24" 2>&1 | tee $OUT/up_rose.log | sed 's/^/rose: /'
    grep -q "E810 UP" $OUT/up_amy.log && grep -q "E810 UP" $OUT/up_rose.log || { echo "E810 RUN FAILED: link"; exit 1; }
fi
RD_A=$(grep -h 'E810 UP' $OUT/up_amy.log | awk '{print $4}')     # 2026-10-20: from e810_link.sh's UP line (no `rdma` tool)
RD_R=$(grep -h 'E810 UP' $OUT/up_rose.log | awk '{print $4}')
echo "rdma devices: amy $RD_A, rose $RD_R"
if has ping; then
    echo "== $(date -u +%T) ibv_rc_pingpong"
    GA=$(on amy "$RC/ibv_devinfo -v -d $RD_A | grep -n 'GID\[' | grep -m1 '::ffff:10.9.9' | sed -E 's/.*GID\[ *([0-9]+)\].*/\1/'")
    GR=$(on rose "$RC/ibv_devinfo -v -d $RD_R | grep -n 'GID\[' | grep -m1 '::ffff:10.9.9' | sed -E 's/.*GID\[ *([0-9]+)\].*/\1/'")
    on amy "timeout 60 $RC/ibv_rc_pingpong -d $RD_A -g ${GA:-1} -s 4096 -n 10000" > $OUT/pingpong_amy.log 2>&1 & sp=$!
    sleep 3
    on rose "timeout 55 $RC/ibv_rc_pingpong -d $RD_R -g ${GR:-1} -s 4096 -n 10000 10.9.9.1" > $OUT/pingpong_rose.log 2>&1
    wait $sp
    grep -h "usec/iter\|Mbit" $OUT/pingpong_*.log | sed 's/^/pingpong: /'
fi
PORT=26000
point() {   # <tag> <c> <s> <extra>
    local tag=$1 c=$2 s=$3 extra=$4; PORT=$((PORT + 4)); local L=$OUT/${tag}_${c}_$s
    on amy "$BENV show; cd $D && sudo stdbuf -oL timeout 300 $N ./rdma_coll_verbs --rank 0 --ranks 2 --hosts $HOSTS --dev $RD_A --coll $c --size $s --port $PORT $extra" > $L.r0.log 2>&1 & local sp=$!
    sleep 2
    on rose "$BENV show; cd $D && sudo stdbuf -oL timeout 290 $N ./rdma_coll_verbs --rank 1 --ranks 2 --hosts $HOSTS --dev $RD_R --coll $c --size $s --port $PORT $extra" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'VERBS COLL (PASS|FAIL)|FAIL: [^(]*' $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -q 'VERBS COLL PASS' $L.r0.log && grep -q 'VERBS COLL PASS' $L.r1.log
}
for part in coll collack; do
    has $part || continue
    extra=""; [ $part = collack ] && extra="--acked"
    echo "== $(date -u +%T) E810 $part"
    first=1
    for c in $COLLS; do for s in $SIZES; do
        point $part $c $s "$extra" || point ${part}_retry $c $s "$extra" || { [ $first = 1 ] && { echo "E810 RUN FAILED: first point"; break 3; }; }
        first=0
    done; done
done
for h in amy rose; do on $h "$RC/rdma -s stat show 2>/dev/null | head -3; ethtool -S \$(ls /sys/bus/pci/devices/*/net 2>/dev/null | head -0) 2>/dev/null | head -0" >/dev/null; done
# E810 down: in cleanup (EXIT trap)
echo "E810 RUN DONE $(date -Is) $OUT"
