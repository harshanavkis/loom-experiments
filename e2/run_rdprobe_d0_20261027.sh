#!/usr/bin/env bash
# READ-AHEAD START DEPTH (2026-10-27 night; owner: "if the performance is too bad, you can come up with a solution"): the
# window 64 left Loom's PTDMA reads unchanged (16 MiB 10.68, 64 KiB 2.46 GB/s), so rdma_flow is not their limit. Next
# suspect: the stream's ramp (a 64 KiB read = one page on demand, then 4 pages per round trip, doubling). The start depth
# is a CSR (RD_CTL[29:24], read_probe --ra-d0; 0 = RA_D0 = 4), so no build: read build 3's image (loom-switch-reads3,
# regression PASS), start depth 4 (the default) vs 8 vs 16 vs 32, per size, interleaved, 50 us between transfers, and back
# to back at 64 KiB. Copy of run_rdprobe_ra3_20261026.sh with the SERVER ON CLARA (rose's U280 is off since its 01:36
# crash, and rose runs another user's jobs: no reboot at night): amy reads clara's host memory. Clara's numbers are for the
# A/B only (another host and slot than Fig 8's rose); bench_env on both, checked on amy (the reader).
#   tmux new-session -d -s rdd0 "bash /home/harshanavkis/loom-experiments/e2/run_rdprobe_d0_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e2/run_rdprobe_d0.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
SW=$C/examples/loom_switch/sw/build_fid
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-reads3/hw/bitstreams/cyt_top.bit}
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
NA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -m 1"
ALL="amy clara"; SRV=clara; SRV_IP=131.159.102.22
export LOOM_HOG="off (NO_HOG)"
OUT=$X/e2/$(date -u +%Y%m%d_%H%M)_rdprobe_d0; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
echo "hosthog: OFF (NO_HOG)"
PTQ=0
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(get_bench|read_probe) '"; done
    [ $PTQ = 1 ] && { on amy "$PQ/ptq_claim.sh release $BDF"; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "RDD0 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
timeout 30 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
    || { echo "RDD0 FAILED: bench_env on amy"; exit 1; }
for h in $ALL; do rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
md5sum $SW/get_bench $SW/read_probe $SW/stamps $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do on $h "md5sum $SW/get_bench $SW/read_probe" | sed "s/^/$h: /"; done | tee -a $OUT/binaries.md5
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
PORT=26500
pt() {   # <name> <read_probe args...>
    local name=$1; shift
    local L=$OUT/$name sp
    PORT=$((PORT + 10))
    on $SRV "cd $SW && sudo stdbuf -oL timeout 300 $NA -C 32-35 ./get_bench --server --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "$BENV show; cd $SW && sudo stdbuf -oL timeout 290 $NA -C 32-35 ./read_probe --client $SRV_IP --port $PORT $*" > $L.client.log 2>&1
    wait $sp
    nst $name || echo "  ($name: RoCE loss counters non-zero, see nstats.log)"
    echo "$name: $(grep -hE '^(ok  |FAIL) (dma|cpu)|FAIL' $L.client.log | tr '\n' '|') $(grep -hoE 'READ PROBE (PASS|FAIL)' $L.client.log)"
    grep -hE '^counters' $L.client.log | sed 's/^/    /'
}
echo "== $(date -u +%T) Loom image $LOOM_IMG on $ALL"
setup $LOOM_IMG loom || { echo "RDD0 FAILED: Loom setup"; exit 1; }
on amy "$PQ/ptq_claim.sh claim $BDF" | sed 's/^/amy: /'; PTQ=1
on amy "ls $DEV" > /dev/null || { echo "RDD0 FAILED: no $DEV on amy"; exit 1; }
D="--mode dma --ptq $DEV --ptq-user --flag"
for s in 4096 16384 65536 262144 1048576 16777216; do
    case $s in 262144) n=10;; 1048576) n=5;; 16777216) n=3;; *) n=20;; esac
    for d0 in 4 8 16 32; do pt dma_${s}_d${d0} $D --len $s --n $n --ra-d0 $d0; done
done
for d0 in 4 16 32; do pt dma_65536_gap0_d${d0} $D --len 65536 --n 20 --gap-us 0 --ra-d0 $d0; done
on amy "$PQ/ptq_claim.sh release $BDF" | sed 's/^/amy: /'; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "RDD0 WARN: setup back failed"
echo "RDD0 DONE $(date -Is) $OUT"
