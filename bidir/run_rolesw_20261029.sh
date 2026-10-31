#!/usr/bin/env bash
# run_rolesw_20261029.sh (2026-10-29 night, goal 5: "check why rose sends only 9.2-10.3 GB/s (amy 12.0) since its 10-29
# reboot"): one-way rose->amy is 11.8-11.9 GB/s (= amy->rose), so only both directions at once are slow, and rose was
# always rdma_mqp's SERVER. Here the roles are swapped per point: A = rose server / amy client (as run_qpw32), B = amy
# server / rose client. If rose->amy stays slow in B, it is a host (amy lands slowly under its load: user manos's jobs since
# 14:12, node 1 full of page cache); if the slow side follows the server role, it is the tool. 1 QP both ways, 512 MiB per
# direction (REPMUL 8), ROUNDS (4) x {A, B} interleaved, nstats after every point, a fresh setup on loss, amy's load logged.
# Copy of run_qpw32_20261029.sh's setup / nstats. RDMA only, two ranks, window 32 (allowed at 2 ranks).
#   tmux new-session -d -s rolesw "bash /home/harshanavkis/loom-experiments/bidir/run_rolesw_20261029.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_rolesw_20261029.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-rxq8k/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ROUNDS=${ROUNDS:-4}; REPMUL=${REPMUL:-8}
ALL="amy rose"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_rolesw; mkdir -p $OUT
M=$X/perf_rdma_landing/build_red
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(bidir_rdma|rdma_mqp) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "ROLESW FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "ROLESW FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $M/ $h.dos.cit.tum.de:$M/; done
md5sum $TW/bidir_rdma $M/rdma_mqp $RDMA_IMG $BENV | tee $OUT/binaries.md5
pair() {   # <log> <rose sends 0|1> <amy sends 0|1> <reps>: rose = server, amy = client (one-way warm-up)
    local sp a="--size 16777216 --msg 16777216 --reps $4 --gap-ms 50 --wait 1 --ack 1"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29000
    on rose "$BENV show; cd $TW && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $2 --peer-sends $3 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $TW && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client ${IP[rose]} $a --send $3 --peer-sends $2 --port $PORT" > $1.amy.log 2>&1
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
PORT=29000
mqp() {   # <log> <server host> <client host>: 1 QP, both ways
    local sp a="--qps 1 --size 1048576 --reps $((REPMUL * 64)) --sq 32 --cmd-guard 16 --flag-in-data"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29000
    on $2 "$BENV show; cd $M && sudo stdbuf -oL timeout 120 $N ./rdma_mqp --server $a --send 1 --peer-sends 1 --port $PORT" > $1.$2.log 2>&1 & sp=$!
    sleep 4
    on $3 "$BENV show; cd $M && sudo stdbuf -oL timeout 110 $N ./rdma_mqp --client ${IP[$2]} $a --send 1 --peer-sends 1 --port $PORT" > $1.$3.log 2>&1
    wait $sp
}
echo "== $(date -u +%T) RDMA image $RDMA_IMG"
setup rdma || { echo "ROLESW FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
for r in $(seq 1 $ROUNDS); do
    for v in A B; do
        [ $v = A ] && { S=rose; Cl=amy; } || { S=amy; Cl=rose; }
        L=$OUT/${v}_run$r
        on amy "uptime; ps -eo user,pcpu --no-headers | awk '{u[\$1]+=\$2} END {for (k in u) if (u[k] > 50) printf \"%s %.0f%% \", k, u[k]; print \"\"}'" > $L.amyload.txt 2>&1
        mqp $L $S $Cl
        nst ${v}_run$r; ok=$?
        for h in amy rose; do grep -q 'RDMA MQP PASS' $L.$h.log || ok=1; done
        echo "round $r $v (server $S): $([ $ok = 0 ] && echo PASS || echo FAIL) rose: $(grep -h 'GB/s (start .. every completion)' $L.rose.log | grep -oE '= [0-9.]+ GB/s') amy: $(grep -h 'GB/s (start .. every completion)' $L.amy.log | grep -oE '= [0-9.]+ GB/s') | amy load: $(tail -n 1 $L.amyload.txt)"
        [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup after_${v}_$r || { echo "ROLESW FAILED: RDMA setup"; exit 1; }; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1 || echo "ROLESW WARN: setup back failed"
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "ROLESW DONE $(date -Is) $OUT"
