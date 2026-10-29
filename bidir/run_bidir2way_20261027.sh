#!/usr/bin/env bash
# 2026-10-27 (owner: measure the prototype's two-way rate for the validation model, Fig 9): RDMA WRITEs between amy and
# rose, image perf_rdma-stamp-noila (the Fig 9 RDMA image), bidir_rdma (build_fid) --size 16777216 --msg 16777216 (one
# 16 MiB WRITE per run), 11 runs per point (run 0 = warm-up, the tool's mean of runs 1-10 + per-run lines). Points per round,
# interleaved: one-way amy -> rose, one-way rose -> amy, both directions at once. The rate = the receiver's data landing
# (first chunk seen .. all present), not completions (testbed pitfall 4). nstats after every point, a fresh setup after any
# loss; one-way warm-up both directions after every setup (pitfall 2). bench_env on, cores 32-35 node 1, V80 none, no hosthog.
# Copy of e2/run_rdchunk4k_20261027.sh's setup / nstats.
#   tmux new-session -d -s bidir2 "bash /home/harshanavkis/loom-experiments/bidir/run_bidir2way_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_bidir2way.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ROUNDS=${ROUNDS:-5}
ALL="amy rose"
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_2way; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
[ -f $X/NO_HOG ] && echo "hosthog: OFF (NO_HOG)"
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./bidir_rdma '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "BIDIR2 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "BIDIR2 FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; done
md5sum $TW/bidir_rdma $RDMA_IMG $BENV | tee $OUT/binaries.md5
pair() {   # <log> <rose sends 0|1> <amy sends 0|1> <reps>: rose = server, amy = client
    local sp a="--size 16777216 --msg 16777216 --reps $4 --gap-ms 50 --wait 1 --ack 1"
    PORT=$((PORT + 10))
    on rose "$BENV show; cd $TW && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $2 --peer-sends $3 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $TW && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client 131.159.102.21 $a --send $3 --peer-sends $2 --port $PORT" > $1.amy.log 2>&1
    wait $sp
}
setup() {   # <tag>, then the one-way warm-up both directions
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $RDMA_IMG none $ALL > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && break
        [ $try = 2 ] && return 1
    done
    pair $OUT/warm_$1_a2r 0 1 3; pair $OUT/warm_$1_r2a 1 0 3
    return 0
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
PORT=28000
echo "== $(date -u +%T) RDMA image $RDMA_IMG"
setup rdma || { echo "BIDIR2 FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
P=(a2r r2a both); declare -A RS=([a2r]=0 [r2a]=1 [both]=1); declare -A AS=([a2r]=1 [r2a]=0 [both]=1)
for r in $(seq 1 $ROUNDS); do
    for ((i = 0; i < 3; i++)); do
        v=${P[$(( (i + r) % 3 ))]}; L=$OUT/${v}_run$r
        pair $L ${RS[$v]} ${AS[$v]} 11
        nst ${v}_run$r; ok=$?
        for h in amy rose; do grep -q 'BIDIR DONE' $L.$h.log || ok=1; done
        echo "round $r $v: $([ $ok = 0 ] && echo PASS || echo FAIL) $(grep -h 'incoming mean' $L.rose.log $L.amy.log | tr '\n' ' ')"
        [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup after_${v}_$r || { echo "BIDIR2 FAILED: RDMA setup"; exit 1; }; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1 || echo "BIDIR2 WARN: setup back failed"
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "BIDIR2 DONE $(date -Is) $OUT"
