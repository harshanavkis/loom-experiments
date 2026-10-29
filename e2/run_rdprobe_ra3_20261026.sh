#!/usr/bin/env bash
# READ PROBE ON READ BUILD 3 (2026-10-26, copy of run_rdprobe_ra_20261026.sh): image loom-switch-reads3 (a stream after a
# page of consecutive reads, no quiet time after a drop by a read, 4 pages ahead); the default vs the first build's start
# (--ra-early --ra-d0 2) vs off, with gaps and back to back.
# READ PROBE ON THE READ BUILD (2026-10-26, copy of run_rdprobe_20261025.sh): image loom-switch-reads (DESIGN.md 17),
# read-ahead on vs off (read_probe --ra-off = RD_CTL bit 8) per size, interleaved; PTDMA reads with --flag.
# Original header:
# READ PROBE (2026-10-25 night, owner: "measure first where a read's time goes and how many bytes are in flight"):
# amy reads rose's host memory through Loom, one point = one size and mode, with stamps on both cards.
#   image loom-switch-stamp on both U280s (V80 none), ptdma_q claimed on amy (user mode), bench_env on, node 1 cores.
#   rose: get_bench --server [--window W] (export 1, answers gets); `stamps arm` on rose before it starts.
#   amy:  read_probe --client (examples/loom_switch/sw/src/read_probe.cpp): n transfers of one size; it arms amy's stamps
#         after its warm-up and prints each transfer's start on the card's time line; --sample = reads in flight.
#   after each point: `stamps dump` on both cards (<point>.stamps_<host>.tsv), nstats of both cards.
# Points: PTDMA window reads 64 B .. 1 MiB (offsets as get_bench), page-aligned 4/64 KiB, the flag in the data vs the
# engine's head register, reads in flight at 1/16 MiB; CPU loads 1 thread 1/4/64 KiB, 4 and 16 threads x 64 KiB (cores
# 24-47) with the ack window 16 (default) and 32.
#   tmux new-session -d -s rdprobe "bash /home/harshanavkis/loom-experiments/e2/run_rdprobe_20261025.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_rdprobe.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
source $C/scripts/fpga/hosthog_loom.sh
SW=$C/examples/loom_switch/sw/build_fid
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-reads3/hw/bitstreams/cyt_top.bit}
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
NA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -m 1"
ALL="amy rose"
OUT=$X/e2/$(date -u +%Y%m%d_%H%M)_rdprobe_ra3; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
if [ -f $X/NO_HOG ]; then echo "hosthog: OFF (NO_HOG)"; else hog_claim 120 amy rose || { echo "RDPROBE FAILED: hosthog"; exit 1; }; fi
PTQ=0
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(get_bench|read_probe) '"; done
    [ $PTQ = 1 ] && { on amy "$PQ/ptq_claim.sh release $BDF"; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f $X/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "RDPROBE FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "RDPROBE FAILED: bench_env on $h"; exit 1; }
done
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
md5sum $SW/get_bench $SW/read_probe $SW/stamps $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do on $h "md5sum $SW/get_bench $SW/read_probe $SW/stamps" | sed "s/^/$h: /"; done | tee -a $OUT/binaries.md5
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
PORT=26000
pt() {   # <name> <server window> <client cores> <read_probe args...>
    local name=$1 sw=$2 cores=$3; shift 3
    local L=$OUT/$name h sp wa=""
    PORT=$((PORT + 10))
    [ $sw = 16 ] || wa="--window $sw"
    on rose "cd $SW && sudo ./stamps arm" > /dev/null 2>&1 || echo "stamps arm failed on rose"
    on rose "$BENV show; cd $SW && sudo stdbuf -oL timeout 300 $NA -C 32-35 ./get_bench --server --port $PORT $wa" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $SW && sudo stdbuf -oL timeout 290 $NA -C $cores ./read_probe --client 131.159.102.21 --port $PORT $wa $*" > $L.client.log 2>&1
    wait $sp
    for h in $ALL; do on $h "cd $SW && sudo ./stamps dump /tmp/rdp_$h.tsv > /dev/null && cat /tmp/rdp_$h.tsv" > $L.stamps_$h.tsv 2>&1; done
    nst $name || echo "  ($name: RoCE loss counters non-zero, see nstats.log)"
    echo "$name: $(grep -hE '^(ok  |FAIL) (dma|cpu)|^in flight \(at most\)|FAIL' $L.client.log | tr '\n' '|') $(grep -hoE 'READ PROBE (PASS|FAIL)' $L.client.log)"
    grep -hE '^counters' $L.client.log | sed 's/^/    /'
    grep -hE 'responder' $L.server.log | sed 's/^/    server /'
}
echo "== $(date -u +%T) Loom image $LOOM_IMG"
setup $LOOM_IMG loom || { echo "RDPROBE FAILED: Loom setup"; exit 1; }
on amy "$PQ/ptq_claim.sh claim $BDF" | sed 's/^/amy: /'; PTQ=1
on amy "ls $DEV" > /dev/null || { echo "RDPROBE FAILED: no $DEV on amy"; exit 1; }
D="--mode dma --ptq $DEV --ptq-user"
# per size, interleaved: the default (a stream after a page of reads, 4 pages ahead), the first build's start (--ra-early
# --ra-d0 2), read-ahead off; 50 us between transfers
for s in 256 1024 4096 16384 65536 262144 1048576 16777216; do
    case $s in 262144) n=10;; 1048576) n=5;; 16777216) n=3;; *) n=20;; esac
    pt dma_${s}_new  16 32-35 $D --len $s --n $n --flag
    pt dma_${s}_first 16 32-35 $D --len $s --n $n --flag --ra-early --ra-d0 2
    pt dma_${s}_off  16 32-35 $D --len $s --n $n --flag --ra-off
done
# back to back (as get_bench): a transfer starts while the last one's read-ahead may still be in flight
for s in 16384 65536 1048576; do
    n=$([ $s = 1048576 ] && echo 5 || echo 20)
    pt dma_${s}_gap0_new 16 32-35 $D --len $s --n $n --flag --gap-us 0
    pt dma_${s}_gap0_off 16 32-35 $D --len $s --n $n --flag --gap-us 0 --ra-off
done
# CPU loads
for s in 1024 4096 65536; do
    n=$([ $s = 65536 ] && echo 2 || echo 20)
    pt cpu_${s}_new 16 32-35 --mode cpu --len $s --n $n
    pt cpu_${s}_off 16 32-35 --mode cpu --len $s --n $n --ra-off
done
on amy "$PQ/ptq_claim.sh release $BDF" | sed 's/^/amy: /'; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "RDPROBE WARN: setup back failed"
echo "RDPROBE DONE $(date -Is) $OUT"
