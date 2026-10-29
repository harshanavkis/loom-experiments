#!/usr/bin/env bash
# 2026-10-27 copy for 4 KiB per READ (owner: the 256 B baseline is not representative; Loom's switch fetches whole 4 KiB
# pages with at most 16 unacknowledged, so RDMA shaped like Loom = one READ per 4 KiB, the RoCE stack's own window of 16).
# Same as the original otherwise (images, sizes, interleaving with the normal READ). Original header:
# RDMA READ at 256 B per READ (2026-10-26, owner: "show the two ceilings in the plot: normal rdma and the 256B per rdma read
# rdma"; Loom's window reads reach the switch as 256 B pieces, the PCIe peer-to-peer path's split): amy reads rose's host
# memory, RDMA image perf_rdma-stamp-noila, rdma_pingpong --read --size S [--chunk 256] (build_rdchunk: one READ per 256 B,
# posted back to back; the client polls the last word, responses land in order; every word checked). Per run the sizes in
# rotated order, each size normal READ then chunked (interleaved), RUNS runs; nstats after every point, a fresh setup after
# any loss; one-way warm-up both directions after every setup. bench_env on, cores 32-35 node 1, V80 none, no hosthog.
#   tmux new-session -d -s rdchunk "bash /home/harshanavkis/loom-experiments/e2/run_rdchunk_20261026.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_rdchunk.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
T=$X/perf_rdma_landing/build_rdchunk; TW=$X/perf_rdma_landing/build_fid
B=/home/harshanavkis/coyote-bitstreams
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=${RUNS:-3}
RSIZES="256 1024 4096 16384 65536 262144 1048576 4194304 16777216"
ALL="amy rose"
OUT=$X/e2/$(date -u +%Y%m%d_%H%M)_rdchunk4k; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
[ -f $X/NO_HOG ] && echo "hosthog: OFF (NO_HOG)"
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(rdma_pingpong|bidir_rdma) '"; done
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "RDCHUNK FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RDCHUNK FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $T/ $h.dos.cit.tum.de:$T/; done
md5sum $T/rdma_pingpong $TW/bidir_rdma $RDMA_IMG $BENV | tee $OUT/binaries.md5
setup() {   # <image> <tag>, then the one-way warm-up both directions
    local try d sp p
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && break
        [ $try = 2 ] && return 1
    done
    [ $1 = $RDMA_IMG ] || return 0
    a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
        on rose "cd $TW && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" >> $OUT/warm.log 2>&1 & sp=$!
        sleep 4
        on amy "cd $TW && sudo timeout 110 $N ./bidir_rdma --client 131.159.102.21 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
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
setup $RDMA_IMG rdma || { echo "RDCHUNK FAILED: RDMA setup"; exit 1; }
nst warm > /dev/null || echo "  (warm-up saw a loss)"
n=0
for r in $(seq 1 $RUNS); do
    set -- $RSIZES; sz=("$@"); k=${#sz[@]}
    for ((i = 0; i < k; i++)); do
        s=${sz[$(( (i + n) % k ))]}
        rr=""; [ $s -ge 1048576 ] && rr="--rounds 200"
        for v in read chunk4096; do
            ch=""; [ $v = chunk4096 ] && ch="--chunk 4096"
            PORT=$((PORT + 10)); L=$OUT/rdma_${v}_${s}_run$r
            on rose "$BENV show; cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_pingpong --server --read --size $s $rr --port $PORT" > $L.server.log 2>&1 & sp=$!
            sleep 4
            on amy "$BENV show; cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_pingpong --client 131.159.102.21 --read --size $s $ch $rr --port $PORT" > $L.client.log 2>&1
            wait $sp
            nst ${v}_${s}_run$r; ok=$?
            grep -q 'RDMA PINGPONG PASS' $L.client.log || ok=1
            echo "run $r $v $s B: $([ $ok = 0 ] && echo PASS || echo FAIL) $(grep -hE 'round trip|FAIL' $L.client.log | cut -c1-200 | tr '\n' ' ')"
            [ $ok = 0 ] || { echo "== loss or failure -> fresh setup"; setup $RDMA_IMG rdma_after_${v}_${s}_$r || { echo "RDCHUNK FAILED: RDMA setup"; exit 1; }; }
        done
    done
    n=$((n + 1))
done
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "RDCHUNK WARN: setup back failed"
echo "RDCHUNK DONE $(date -Is) $OUT"
