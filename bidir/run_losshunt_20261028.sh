#!/usr/bin/env bash
# 2026-10-28 03:20 (night): where does the window-32 both-way loss happen (20261028_0259_qpcurve q2 both run2)? perf_rdma-w32,
# amy <-> rose, rdma_mqp 2 QPs both ways (as qpcurve), up to MAXPTS points; FULL nstats (MAC RX/TX, RoCE RX/TX, IBV RX/TX, PSN
# drop, Retrans, STRM down) before and after every point on both hosts; on a loss: keep the counters, fresh setup, go on.
# Setup / warm-up / mqp functions copied from run_qpcurve_20261027.sh. Then waits for loom-switch-w32 and runs the
# U280-only regression vs build 3 (as night_w32b). Prints HUNT_DONE, STAGE_B_DONE.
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
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_losshunt; mkdir -p $OUT
M=$X/perf_rdma_landing/build_red
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
[ -f $X/NO_HOG ] && echo "hosthog: OFF (NO_HOG)"
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(bidir_rdma|rdma_mqp) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "QPCURVE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "QPCURVE FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $M/ $h.dos.cit.tum.de:$M/; done
md5sum $TW/bidir_rdma $M/rdma_mqp $RDMA_IMG $BENV | tee $OUT/binaries.md5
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
full() {   # <tag>: every counter of both hosts on one line each
    local h
    for h in $ALL; do
        echo "full $1 $h: $(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E 'pkgs|cnt|down' | tr '\n' ' ')" >> $OUT/full.log
    done
}
lossy() { tail -n 2 $OUT/full.log | grep -qvE 'PSN drop cnt: 0 Retrans cnt: 0 '; }
PORT=29000
mqp() {   # <log> <N> <both 0|1>: rose = server (sends if both), amy = client (always sends)
    local sp a="--qps $2 --size 1048576 --reps $((64 / $2)) --sq 32 --cmd-guard 16 --flag-in-data"
    PORT=$((PORT + 10)); [ $PORT -gt 32700 ] && PORT=29000
    on rose "$BENV show; cd $M && sudo stdbuf -oL timeout 120 $N ./rdma_mqp --server $a --send $3 --peer-sends 1 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $M && sudo stdbuf -oL timeout 110 $N ./rdma_mqp --client 131.159.102.21 $a --send 1 --peer-sends $3 --port $PORT" > $1.amy.log 2>&1
    wait $sp
}
MAXPTS=${MAXPTS:-40}; losses=0
setup rdma || { echo "HUNT FAILED: setup"; exit 1; }
full setup0
for i in $(seq 1 $MAXPTS); do
    mqp $OUT/p${i} 2 1
    full p$i
    r=$(grep -h -oE 'sent .* = \S+ GB/s' $OUT/p${i}.*.log | sed -E 's/.* = (\S+) GB\/s/\1/' | tr '\n' ' ')
    if lossy; then losses=$((losses + 1)); echo "point $i: LOSS ($r)"; tail -n 2 $OUT/full.log; setup rdma$i || exit 1; full setup$i
    else echo "point $i: ok $r"; fi
done
echo "HUNT_DONE $(date -u +%H:%M) losses $losses of $MAXPTS ($OUT)"
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" > /dev/null; done
LI=$B/loom-switch-w32/hw/bitstreams/cyt_top.bit
while [ ! -f $LI ]; do grep -q -E 'EXIT [1-9]' $X/wait_switch_w32.log 2>/dev/null && { echo "BUILD switch FAILED"; echo STAGE_B_DONE; exit 1; }; sleep 60; done; sleep 30
echo "== $(date -u +%H:%M) regression of $LI"
RO=$X/regress/20261028_loom-switch-w32; mkdir -p $RO
cd $C && LOOM_HOG='off (NO_HOG)' COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv \
    bash examples/loom_switch/regress.sh $RO --setup $LI none 2>&1 | tail -n 80
echo "STAGE_B_DONE $(date -u +%H:%M)"
