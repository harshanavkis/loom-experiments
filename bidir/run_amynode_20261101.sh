#!/usr/bin/env bash
# run_amynode_20261101.sh (2026-11-01 ~01:15, owner "do whatever you want, fix this problem"): RDMA pairs
# (bidir/20261101_0103_pairbw) show data INTO AMY runs 9.1-9.2 GB/s both ways from any sender (rose or clara) while amy's own
# sends run 12.0-12.1 and the IOMMU has 0 IOTLB misses: amy's landing while its card also reads. Is it amy's node-1 memory
# (the U280's socket; 651 GB page cache, foreign load since 10-29)? amy <-> rose, 1 QP both ways, 512 MiB per direction
# (rdma_mqp as run_rolesw), ROUNDS (3) x cases interleaved, amy = server:
#   N1   amy buffers node 1, cores 32-35 (as every run so far)
#   N0   amy buffers node 0, cores 32-35
#   N0C  amy buffers node 0, cores 16-19 (node 0)
# rose always node 1, cores 32-35. perf_rdma-f6m on amy + rose, one-way warm-up both directions after the setup, nstats after
# every point (a loss -> fresh setup). amy's node-1 meminfo + load logged per point. 2 ranks only.
#   tmux new-session -d -s amynode "bash /home/harshanavkis/loom-experiments/bidir/run_amynode_20261101.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_amynode_20261101.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
NU=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
N="$NU -C 32-35 -m 1"
ROUNDS=${ROUNDS:-3}; REPMUL=${REPMUL:-8}; CASES=${CASES:-N1 N0 N0C}
declare -A AN=([N1]="-C 32-35 -m 1" [N0]="-C 32-35 -m 0" [N0C]="-C 16-19 -m 0")
ALL="amy rose"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_amynode; mkdir -p $OUT
M=$X/perf_rdma_landing/build_red
export LOOM_HOG="off (NO_HOG)"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(bidir_rdma|rdma_mqp) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "AMYNODE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "AMYNODE FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $TW/ $h.dos.cit.tum.de:$TW/; rsync -a $M/ $h.dos.cit.tum.de:$M/; done
md5sum $TW/bidir_rdma $M/rdma_mqp $RDMA_IMG $BENV | tee $OUT/binaries.md5
PORT=29500
pair() {   # <log> <rose sends 0|1> <amy sends 0|1>: one-way warm-up, rose = server
    local sp a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29500
    on rose "cd $TW && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $2 --peer-sends $3 --port $PORT" > $1.rose.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $TW && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client ${IP[rose]} $a --send $3 --peer-sends $2 --port $PORT" > $1.amy.log 2>&1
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
    pair $OUT/warm_$1_a2r 0 1; pair $OUT/warm_$1_r2a 1 0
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
mqp() {   # <log> <amy numactl args>: amy = server, 1 QP both ways
    local sp a="--qps 1 --size 1048576 --reps $((REPMUL * 64)) --sq 32 --cmd-guard 16 --flag-in-data"
    PORT=$((PORT + 20)); [ $PORT -gt 32700 ] && PORT=29500
    on amy "$BENV show; cd $M && sudo stdbuf -oL timeout 120 $NU $2 ./rdma_mqp --server $a --send 1 --peer-sends 1 --port $PORT" > $1.amy.log 2>&1 & sp=$!
    sleep 4
    on rose "$BENV show; cd $M && sudo stdbuf -oL timeout 110 $N ./rdma_mqp --client ${IP[amy]} $a --send 1 --peer-sends 1 --port $PORT" > $1.rose.log 2>&1
    wait $sp
}
echo "== $(date -u +%T) RDMA image $RDMA_IMG, amy <-> rose, cases $CASES x $ROUNDS"
setup rdma || { echo "AMYNODE FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
for r in $(seq 1 $ROUNDS); do
    for v in $CASES; do
        L=$OUT/${v}_run$r
        on amy "grep -E 'Node 1 (MemFree|FilePages)' /sys/devices/system/node/node1/meminfo | tr -s ' ' | tr '\n' ' '; ps -eo user,pcpu --no-headers | awk '{u[\$1]+=\$2} END {for (k in u) if (u[k] > 50) printf \"%s %.0f%% \", k, u[k]; print \"\"}'" > $L.amyload.txt 2>&1
        mqp $L "${AN[$v]}"
        nst ${v}_run$r; ok=$?
        for h in amy rose; do grep -q 'RDMA MQP PASS' $L.$h.log || ok=1; done
        echo "round $r $v (amy ${AN[$v]}): $([ $ok = 0 ] && echo PASS || echo FAIL) amy sends $(grep -h 'GB/s (start .. every completion)' $L.amy.log | grep -oE '[0-9.]+ GB/s') rose sends (into amy) $(grep -h 'GB/s (start .. every completion)' $L.rose.log | grep -oE '[0-9.]+ GB/s') | amy: $(cat $L.amyload.txt)"
        [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup after_${v}_$r || { echo "AMYNODE FAILED: RDMA setup"; exit 1; }; }
    done
done
echo "== $(date -u +%T) back to the Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1 || echo "AMYNODE WARN: setup back failed"
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "AMYNODE DONE $(date -Is) $OUT"
