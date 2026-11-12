#!/usr/bin/env bash
# run_clara_20261101.sh (2026-11-01 ~01:10, owner "do whatever you want, fix this problem"): the Loom pairs
# (bidir/*_lpairbw) show clara SENDS only 9.8-10.2 GB/s when it also lands (into clara 11.3-11.4; amy<->rose 11.1 both);
# 3-rank Loom runs at ~9.9 = clara's pace. clara: no IOMMU (ioctl PTDMA), node 1 (the U280's socket) 157 GB vs node 0 220 GB
# (BERT DIMM map-outs P1A0/P1C0/P1D0). Which is it: the submit path or node-1 memory? amy (server, user-mode PTDMA, node 1)
# <-> clara (client, ioctl), ce_remote 16 MiB x 11, ROUNDS (3) x cases interleaved:
#   A  both ways, clara memory node 1 (as the pairs)        B  clara -> amy one way (amy --no-send), clara node 1
#   C  amy -> clara one way (clara --no-send), clara node 1  D  both ways, clara memory node 0 (cores 32-35 = node 1 CPU)
#   E  clara -> amy one way, clara memory node 0
# loom-switch-f6m on amy + clara (rose not used), one setup, one ptq claim, csrs 207/137 + nstats after every point (stop on
# a loss or drain), boot ids. Rates = the receiver's "landed .. after its first data" median of the last 10 copies.
#   tmux new-session -d -s clara "bash /home/harshanavkis/loom-experiments/bidir/run_clara_20261101.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_clara_20261101.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build
SW=$C/examples/loom_switch/sw/build
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
NU=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
ROUNDS=${ROUNDS:-3}; CASES=${CASES:-A B C D E}
ALL="amy clara"
declare -A IP=([amy]=131.159.102.20 [clara]=131.159.102.22)
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_clara; mkdir -p $OUT
export LOOM_HOG="off (NO_HOG)"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./ce_remote '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "CLARA FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "CLARA FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_remote $SW/csrs $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
rsync -a $CE/ amy.dos.cit.tum.de:$CE/; rsync -a $SW/ amy.dos.cit.tum.de:$SW/
declare -A BOOT
for h in $ALL; do BOOT[$h]=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null); done
alive() { local h b bad=0; for h in $ALL; do b=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null)
    [ -n "$b" ] && [ "$b" = "${BOOT[$h]}" ] || { echo "HOST RESET $h after $1"; bad=1; }; done; return $bad; }
declare -A LASTL=()
after() {   # <tag>: csrs + nstats; 1 on loss (counters grew) or a drain
    local tag=$1 h out c cur bad=0
    for h in $ALL; do
        c=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo ./csrs 207 137" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "$tag $h: csrs $c| $out" >> $OUT/after.log
        cur=$(echo "$out" | sed -n 's/.*PSN drop cnt: \([0-9]*\) Retrans cnt: \([0-9]*\) STRM down: \([0-9]*\).*/\1 \2 \3/p')
        if [ -z "$cur" ] || [ "$cur" != "${LASTL[$h]:-0 0 0}" ]; then bad=1; echo "  LOSS at $tag on $h: $out"; fi
        [ -n "$cur" ] && LASTL[$h]="$cur"
        echo "$c" | grep -qE '(^| )207=0 ' || { bad=1; echo "  DRAIN at $tag on $h: $c"; }
    done
    return $bad
}
rate() { sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $1 | tail -10 | sort -n | awk '{a[NR]=$1} END {if (NR) printf "%.2f", a[int((NR+1)/2)]; else printf "-"}'; }
UA="--engine ptdma --ptq $DEV --ptq-user"; UC="--engine ptdma --ptq $DEV"
PORT=31700
point() {   # <L> <amy extra> <clara extra> <clara numactl>
    local sp; PORT=$((PORT + 10))
    on amy "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $NU -C 32-35 -m 1 ./ce_remote --bidir-server $UA --size 16777216 --reps 11 --port $PORT $2" > $1.amy.log 2>&1 & sp=$!
    sleep 4
    on clara "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $NU $4 ./ce_remote --bidir-client ${IP[amy]} $UC --size 16777216 --reps 11 --port $PORT $3" > $1.clara.log 2>&1
    wait $sp
    grep -q 'BIDIR PASS' $1.amy.log && grep -q 'BIDIR PASS' $1.clara.log
}
declare -A CA=([A]="|||-C 32-35 -m 1" [B]="|--no-send||-C 32-35 -m 1" [C]="||--no-send|-C 32-35 -m 1" [D]="|||-C 32-35 -m 0" [E]="|--no-send||-C 32-35 -m 0")
declare -A CD=([A]="both ways, clara node 1" [B]="clara->amy one way, clara node 1" [C]="amy->clara one way, clara node 1" [D]="both ways, clara memory node 0" [E]="clara->amy one way, clara memory node 0")
echo "== $(date -u +%T) Loom image $LOOM_IMG on amy + clara, cases $CASES x $ROUNDS"
$C/scripts/fpga/setup_loom_hosts.sh $LOOM_IMG none $ALL > $OUT/setup.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup.log
[ "$(grep -c '^SETUP OK' $OUT/setup.log)" = 2 ] || { echo "CLARA FAILED: setup"; exit 1; }
ptq claim > $OUT/ptq_claim.log 2>&1; PTQ=1
after setup > /dev/null || { echo "CLARA FAILED: counters not clean after setup"; exit 1; }
for r in $(seq 1 $ROUNDS); do
    for v in $CASES; do
        IFS='|' read -r _ ea ec nc <<< "${CA[$v]}"
        L=$OUT/${v}_run$r
        point $L "$ea" "$ec" "$nc" && ok=PASS || ok=FAIL
        alive ${v}_run$r || { echo "CLARA STOPPED: host reset"; exit 1; }
        echo "round $r $v (${CD[$v]}): $ok clara->amy $(rate $L.amy.log) GB/s, amy->clara $(rate $L.clara.log) GB/s"
        after ${v}_run$r || { echo "CLARA STOPPED: loss or drain at $v $r"; exit 1; }
    done
done
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "CLARA DONE $(date -Is) $OUT"
