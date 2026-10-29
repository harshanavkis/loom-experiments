#!/usr/bin/env bash
# 2026-10-26 "c" (owner: "add this plot to the paper too"): copy of run_reads_20261026b.sh on READ BUILD 2 (loom-switch-reads,
# the image on hand until build 3), Loom with and without read-ahead + RDMA, one session; ports 29000+.
# 2026-10-26 "b": copy of run_reads_20261026.sh for READ BUILD 3 (loom-switch-reads3); ports 27000+; every Loom run twice,
# with read-ahead (loom_get_run*) and without (loom_getnora_run*, get_bench --ra-off), interleaved (owner 2026-10-26).
# 2026-10-26 copy of run_reads_20261025b.sh for the READ BUILD (DESIGN.md 17: read-ahead, one packet per get, the slot
# count fix): Loom image LOOM_IMG default loom-switch-reads (build_oct25_reads), RDMA image unchanged; get_bench now times
# PTDMA reads to the flag in the data's last 8 B (as rdma_pingpong --read polls) and prints the head register time too;
# ports below 32768. Everything else as the 10-25 runs (same sizes, RUNS, cores, bench_env).
# READS for Fig 9 (d) (2026-10-25, owner: "for completeness"; benchmark first, optimize later): amy reads rose's host memory.
#   Loom block (U280_LOOM, ptdma_q claimed on amy, user mode): get_bench --server on rose, get_bench --client on amy:
#     latency 8/32 B loads, bulk = CPU 32 B streaming loads 64 B .. 16 MiB (--bulk-max), dma = amy's PTDMA engine reads the
#     window 64 B .. 16 MiB (--ptq, new mode); one transfer at a time, every byte checked; RUNS runs.
#   RDMA block (U280_RDMA, one-way warm-up both directions): rdma_pingpong --read --size S (S = 8 B and 64 B .. 16 MiB x4),
#     the client READs S bytes of rose's buffer and polls the last word; RUNS runs per size, sizes rotated per run; nstats
#     after every point.
# bench_env on, cores 32-35 node 1, V80 none, no hosthog while ~/loom-experiments/NO_HOG exists. Waits for the stamp
# diagnostic (MQP DONE in e5_ptdma/run_mqp_stamps.log) first.
#   tmux new-session -d -s reads "bash /home/harshanavkis/loom-experiments/e2/run_reads_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_reads.log"
# 2026-10-25 copy "b" (owner: everything on the new image pair): images LOOM_IMG / RDMA_IMG (default loom-switch-stamp /
# perf_rdma-stamp-noila), binaries from the build_fid dirs (same sources), no waiting at the start, RoCE counters logged after
# every Loom get run (nstats.log, not gated: a first look at loss on the read path).
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
source $C/scripts/fpga/hosthog_loom.sh
SW=$C/examples/loom_switch/sw/build_fid; T=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-reads/hw/bitstreams/cyt_top.bit}
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=${RUNS:-3}; PARTS=${PARTS:-"loom rdma"}
RSIZES="8 64 256 1024 4096 16384 65536 262144 1048576 4194304 16777216"
ALL="amy rose"
OUT=$X/e2/$(date -u +%Y%m%d_%H%M)_reads; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
if [ -f $X/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"; else hog_claim 120 amy rose || { echo "READS FAILED: hosthog"; exit 1; }; fi
PTQ=0
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(get_bench|rdma_pingpong|bidir_rdma) '"; done
    [ $PTQ = 1 ] && { on amy "$PQ/ptq_claim.sh release $BDF"; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f $X/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "READS FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "READS FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
md5sum $SW/get_bench $T/rdma_pingpong $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do on $h "md5sum $SW/get_bench" | sed "s/^/$h: /"; done | tee -a $OUT/binaries.md5
setup() {   # <image> <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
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
PORT=29000
if has loom; then
    echo "== $(date -u +%T) Loom: get_bench (loads + PTDMA reads), rose serves, amy reads"
    setup $LOOM_IMG loom || { echo "READS FAILED: Loom setup"; exit 1; }
    on amy "$PQ/ptq_claim.sh claim $BDF" | sed 's/^/amy: /'; PTQ=1
    on amy "ls $DEV" > /dev/null || { echo "READS FAILED: no $DEV on amy"; exit 1; }
    for r in $(seq 1 $RUNS); do
      # owner 2026-10-26: Loom with and without read-ahead (get_bench --ra-off = RD_CTL bit 8), same image, interleaved
      for v in get getnora; do
        ra=""; [ $v = getnora ] && ra="--ra-off"
        PORT=$((PORT + 10)); L=$OUT/loom_${v}_run$r
        on rose "$BENV show; cd $SW && sudo stdbuf -oL timeout 600 $N ./get_bench --server --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 4
        on amy "$BENV show; cd $SW && sudo stdbuf -oL timeout 590 $N ./get_bench --client 131.159.102.21 --port $PORT --bulk-max 16777216 --ptq $DEV --ptq-user $ra" > $L.client.log 2>&1
        wait $sp
        echo "run $r $v: $(grep -cE '^  ok ' $L.client.log) ok lines, $(grep -hE 'FAIL' $L.client.log | head -3 | tr '\n' '|') $(grep -hoE 'GET BENCH (PASS|FAIL)' $L.client.log)"
        grep -hE '^  (ok|FAIL) ' $L.client.log | sed 's/^/    /'
        nst loom_${v}_run$r || echo "  (Loom $v run $r: RoCE loss counters non-zero, see nstats.log)"
        grep -q 'GET BENCH PASS' $L.client.log || { echo "READS WARN: Loom $v run $r failed"; break 2; }
      done
    done
    on amy "$PQ/ptq_claim.sh release $BDF" | sed 's/^/amy: /'; PTQ=0
fi
if has rdma; then
    echo "== $(date -u +%T) RDMA: rdma_pingpong --read, amy reads rose"
    setup $RDMA_IMG rdma || { echo "READS FAILED: RDMA setup"; exit 1; }
    a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
        on rose "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & sp=$!
        sleep 4
        on amy "cd $T && sudo timeout 110 $N ./bidir_rdma --client 131.159.102.21 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
    nst warm > /dev/null || echo "  (warm-up saw a loss)"
    n=0
    for r in $(seq 1 $RUNS); do
        set -- $RSIZES; sz=("$@"); k=${#sz[@]}
        for ((i = 0; i < k; i++)); do
            s=${sz[$(( (i + n) % k ))]}; [ $s = 8 ] && sa=0 || sa=$s
            PORT=$((PORT + 10)); L=$OUT/rdma_read_${s}_run$r
            on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 120 $N ./rdma_pingpong --server --read --size $sa --port $PORT" > $L.server.log 2>&1 & sp=$!
            sleep 4
            on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 115 $N ./rdma_pingpong --client 131.159.102.21 --read --size $sa --port $PORT" > $L.client.log 2>&1
            wait $sp
            nst read_${s}_run$r; ok=$?
            grep -q 'RDMA PINGPONG PASS' $L.client.log || ok=1
            echo "run $r $s B: $([ $ok = 0 ] && echo PASS || echo FAIL) $(grep -hE 'round trip|FAIL' $L.client.log | cut -c1-200 | tr '\n' ' ')"
            [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup $RDMA_IMG rdma_after_${s}_$r || { echo "READS FAILED: RDMA setup"; exit 1; }; }
        done
        n=$((n + 1))
    done
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "READS WARN: setup back failed"
fi
echo "READS DONE $(date -Is) $OUT"
