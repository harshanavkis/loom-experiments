#!/usr/bin/env bash
# 2026-10-25 (owner: card-wide software cap on RDMA data in flight = Loom's window, check it does not cut throughput):
# 2 ranks amy/rose, RDMA image (perf_rdma-stamp-noila), fresh setup + one-way warm-up per point and variant, nstats per point,
# bench_env on, no hosthog while ~/loom-experiments/NO_HOG exists. Variants (order rotated per point):
#   e5     rdma_coll_e5 --host --acked                      today's 2-rank E5 binary (reference, 20261024_0815_e5stage)
#   step   rdma_colln --ranks 2 --host --acked-step         the N-rank tool, no cap (one peer: = --acked)
#   cap16  step + --cap 65536                               pieces of 16 KiB (default)
#   cap8   step + --cap 65536 --cap-piece 8192
#   cap32  step + --cap 65536 --cap-piece 32768
#   cap128 / cap256  step + --cap 131072 / 262144 (16 KiB pieces): where throughput recovers (mqp: 64 KiB = 5.8 GB/s a way)
# Points: POINTS (default ag/a2a/rs/ar_ring 16 MiB, ag 64 KiB, ag 1 MiB). Waits for MQP DONE/FAILED in run_mqp_cap.log first.
#   tmux new-session -d -s cap2 "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_cap2_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_cap2.log"
set -u
X=/home/harshanavkis/loom-experiments
while ! grep -qE 'MQP (DONE|FAILED)' $X/e5_ptdma/run_mqp_cap.log; do sleep 30; done
while tmux has-session -t mqpcap 2>/dev/null; do sleep 10; done
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
source $C/scripts/fpga/hosthog_loom.sh
T=$X/perf_rdma_landing/build_hp
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RDMA_IMG=${RDMA_IMG:-/home/harshanavkis/coyote-bitstreams/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
VARS=${VARS:-e5 step cap16 cap8 cap32}
POINTS=${POINTS:-"ag:16777216 a2a:16777216 rs:16777216 ar_ring:16777216 ag:65536 ag:1048576"}
RUNS=11
ALL="amy rose"
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_cap2; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
if [ -f $X/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"; else hog_claim 120 amy rose || { echo "CAP2 FAILED: hosthog"; exit 1; }; fi
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_coll_e5|rdma_colln|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "CAP2 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "CAP2 FAILED: bench_env on $h"; exit 1; }
done
md5sum $T/rdma_coll_e5 $T/rdma_colln $T/bidir_rdma $RDMA_IMG $BENV | tee $OUT/binaries.md5
setup() {   # <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $RDMA_IMG none $ALL > $OUT/setup_$1.log 2>&1
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && return 0
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
    done
    return 1
}
nst() {   # <tag>: returns 1 on any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" >> $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "  LOSS $1 $h: $out"; }
    done
    return $bad
}
PORT=33000
warm() {
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
        on amy "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
        sleep 4
        on rose "cd $T && sudo timeout 110 $N ./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
}
declare -A RX=([step]="--host --acked-step" [cap16]="--host --acked-step --cap 65536" [cap8]="--host --acked-step --cap 65536 --cap-piece 8192" [cap32]="--host --acked-step --cap 65536 --cap-piece 32768"
              [cap128]="--host --acked-step --cap 131072" [cap256]="--host --acked-step --cap 262144"
              [stepg]="--host --acked-step --cmd-guard 8")   # 2026-10-25: command-FIFO guard (fault 2 fix)
run() {   # <variant> <c> <s> <tag>: the two ranks
    local v=$1 c=$2 s=$3 L=$OUT/$4_$2_$3 sp; PORT=$((PORT + 10))
    if [ $v = e5 ]; then
        on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_coll_e5 --server --host --acked --coll $c --size $s --runs $RUNS --port $PORT" > $L.r0.log 2>&1 & sp=$!
        sleep 20
        on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_coll_e5 --client 131.159.102.20 --host --acked --coll $c --size $s --runs $RUNS --port $PORT" > $L.r1.log 2>&1
        wait $sp; local pass='RDMA COLL PASS'
    else
        on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_colln --rank 0 --ranks 2 --hosts 131.159.102.20,131.159.102.21 ${RX[$v]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r0.log 2>&1 & sp=$!
        sleep 6
        on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_colln --rank 1 --ranks 2 --hosts 131.159.102.20,131.159.102.21 ${RX[$v]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r1.log 2>&1
        wait $sp; local pass='RDMA COLLN PASS'
    fi
    echo "$4 $c $s: $(grep -hE 'median|cap:' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -q "$pass" $L.r0.log && grep -q "$pass" $L.r1.log
}
pt() {   # <variant> <c> <s> <try>: 2 = setup failed
    local tag=$1$([ $4 -gt 1 ] && echo _try$4)
    setup ${tag}_${2}_$3 || return 2
    warm; nst warm_${tag}_${2}_$3 > /dev/null || echo "  (warm-up before $tag $2 $3 saw a loss; point still measured)"
    run $1 $2 $3 $tag; local rc=$?
    nst ${tag}_${2}_$3 || rc=1
    return $rc
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
n=0
for p in $POINTS; do
    c=${p%%:*}; s=${p##*:}
    for v in $(rot $n $VARS); do
        pt $v $c $s 1; rc=$?
        [ $rc = 2 ] && { echo "CAP2 FAILED: setup before $v $c $s"; exit 1; }
        if [ $rc != 0 ]; then
            echo "== $v $c $s failed or lost packets -> one fresh setup + redo"
            pt $v $c $s 2; rc=$?
            [ $rc = 2 ] && { echo "CAP2 FAILED: setup before $v $c $s"; exit 1; }
            [ $rc = 0 ] || echo "CAP2 WARN: $v $c $s failed again, going on"
        fi
    done
    n=$((n + 1))
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP' $OUT/setup_back.log
echo "CAP2 DONE $(date -Is) $OUT"
