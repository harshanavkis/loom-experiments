#!/usr/bin/env bash
# run_lpairbw_20261101.sh (2026-11-01 night, goal 3: Loom 3 ranks w32 moves only ~8.2 GB/s per rank at 16 MiB (ag 4,099 us)
# vs 11.4-11.9 both ways at 2 ranks; RDMA 3 ranks ~8.7): which host limits? Loom counterpart of run_pairbw_20261031.sh:
# every PAIR both ways, TWO ranks at a time: ce_remote --bidir 16 MiB x 11 (as lreset3 case B), then one way each direction
# (--bidir with one side not sending is not available -> ce_remote one-way = put from the client: --put-client/--put-server
# is NOT used; one way = the bidir pair with the landing rates of the receive side only). amy + rose user-mode PTDMA, clara
# ioctl (no IOMMU). loom-switch-f6m on all three, one setup, one ptq claim; csrs 207/137 + nstats of all three after every
# point (a loss or drain -> stop). Landing rate per direction from the receiver's "landed .. after its first data" lines.
# bench_env on, cores 32-35 node 1, no hosthog. Ports from 31500.
#   tmux new-session -d -s lpairbw "bash /home/harshanavkis/loom-experiments/bidir/run_lpairbw_20261101.sh 2>&1 | tee /home/harshanavkis/loom-experiments/bidir/run_lpairbw_20261101.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build
SW=$C/examples/loom_switch/sw/build
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
ROUNDS=${ROUNDS:-3}
PAIRS=${PAIRS:-"amy:rose rose:clara amy:clara"}
ALL="amy rose clara"
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
OUT=$X/bidir/$(date -u +%Y%m%d_%H%M)_lpairbw; mkdir -p $OUT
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
trap 'echo "LPAIRBW FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "LPAIRBW FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_remote $SW/csrs $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
declare -A BOOT
for h in $ALL; do BOOT[$h]=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null); done
alive() { local h b bad=0; for h in $ALL; do b=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null)
    [ -n "$b" ] && [ "$b" = "${BOOT[$h]}" ] || { echo "HOST RESET $h after $1"; bad=1; }; done; return $bad; }
declare -A LASTL=()
after() {   # <tag>: csrs + nstats of all three; 1 on loss (counters grew) or a drain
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
u() { [ $1 = clara ] && echo "--engine ptdma --ptq $DEV" || echo "--engine ptdma --ptq $DEV --ptq-user"; }
rate() { sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $1 | tail -10 | sort -n | awk '{a[NR]=$1} END {if (NR) printf "%.2f", a[int((NR+1)/2)]; else printf "-"}'; }
PORT=31500
bidir() {   # <L> <server> <client>: both send 16 MiB x 11, unpaced
    local sp; PORT=$((PORT + 10))
    on $2 "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --bidir-server $(u $2) --size 16777216 --reps 11 --port $PORT" > $1.$2.log 2>&1 & sp=$!
    sleep 4
    on $3 "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_remote --bidir-client ${IP[$2]} $(u $3) --size 16777216 --reps 11 --port $PORT" > $1.$3.log 2>&1
    wait $sp
    grep -q 'BIDIR PASS' $1.$2.log && grep -q 'BIDIR PASS' $1.$3.log
}
echo "== $(date -u +%T) Loom image $LOOM_IMG, pairs $PAIRS (bidir 16 MiB x 11)"
$C/scripts/fpga/setup_loom_hosts.sh $LOOM_IMG none $ALL > $OUT/setup.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup.log
[ "$(grep -c '^SETUP OK' $OUT/setup.log)" = 3 ] || { echo "LPAIRBW FAILED: setup"; exit 1; }
ptq claim > $OUT/ptq_claim.log 2>&1; PTQ=1
after setup > /dev/null || { echo "LPAIRBW FAILED: counters not clean after setup"; exit 1; }
for r in $(seq 1 $ROUNDS); do
    for p in $PAIRS; do
        a=${p%:*}; b=${p#*:}
        if [ $((r % 2)) = 1 ]; then S=$a; Cl=$b; else S=$b; Cl=$a; fi
        L=$OUT/${a}_${b}_run$r
        bidir $L $S $Cl && ok=PASS || ok=FAIL
        alive ${a}_${b}_run$r || { echo "LPAIRBW STOPPED: host reset"; exit 1; }
        echo "round $r $a<->$b (server $S): $ok into $a $(rate $L.$a.log) GB/s, into $b $(rate $L.$b.log) GB/s (median of the last 10 copies)"
        after ${a}_${b}_run$r || { echo "LPAIRBW STOPPED: loss or drain at $a $b $r"; exit 1; }
    done
done
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "LPAIRBW DONE $(date -Is) $OUT"
