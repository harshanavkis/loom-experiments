#!/usr/bin/env bash
# run_l3ab_20261101.sh (2026-11-01 ~00:20, owner "do whatever you want, fix this problem"): Loom 3 ranks --window 32 on
# loom-switch-f6m is SLOWER than the 10-25 window-16 run (loom-switch-stamp) from 256 KiB (ag 16 MiB 4,099 vs 3,403 us). A/B on
# ONE setup: window 16 vs 32 interleaved (order alternating per round), ag + a2a at 1 KiB .. 16 MiB ascending, ROUNDS (2). -> is it the
# window or the image/hosts? Copy of run_l3w32_20261031.sh (same checks after every point, stops on any anomaly).
# Header of the original:
# run_l3w32_20261031.sh (2026-10-31 night): Loom at THREE ranks with --window 32 on loom-switch-f6m (rx FIFO 8192, 6-bit
# retransmitter slots, no card cap, ingress drain guard CSR 208 = 10 ms, HLS F1-F6, RDMA_MEM_SHIFT 0) = the case that reset
# amy, rose and clara on 10-28 20:47 (loom-switch-icrc, verify3 ag 1 MiB). Owner OK required before starting.
# Same collectives and options as Fig 9's Loom side (run_lstep_w32_20261028.sh): ce_colln --acked-step --flag-in-data
# --window 32 (bc also --ack-store), amy + rose user-mode PTDMA, clara ioctl (no IOMMU); ce_colln from build_red (reduce_cpu
# timed in place, as the 2-rank redloom of 10-28, so the model can take the reductions of the same run).
#   verify3  --verify, SIZE-MAJOR ascending: every collective at 1 KiB, then every collective at 4 KiB, ... up to 16 MiB
#   loom3    timed (11 runs), Fig 9 block order: per collective sizes ascending, bc in both ack variants interleaved
# One setup, one ptq claim. After EVERY point: boot ids of all three (changed/dead -> stop), CSR 207 (drain cycles, must stay 0)
# / 137 (dropped msgs) / 208 (threshold) and full nstats of all three cards (PSN drop / Retrans / STRM down must not grow),
# N8550 counters of the three ports (output discards toward each card, CRC). ANY anomaly (point failed, loss, drain, reset)
# -> the script STOPS (no redo at 3 ranks w32), the cards are left as they are for inspection. No automatic recovery: clara
# is the session host, never reboot it from here. bench_env on, cores 32-35 node 1, no hosthog (NO_HOG), ports from 30000.
#   tmux new-session -d -s l3ab "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_l3ab_20261101.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_l3ab_20261101.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build_red
SW=$C/examples/loom_switch/sw/build
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
declare -A SWP=([amy]=1/0/12 [rose]=1/0/9 [clara]=1/0/11)
PARTS=${PARTS:-verify3 loom3}
COLLS=${COLLS:-ag a2a}; SIZES=${SIZES:-1024 65536 262144 1048576 4194304 16777216}   # ascending from 1 KiB (every Loom run starts small)
ALL="amy rose clara"; HOSTS3=131.159.102.20,131.159.102.21,131.159.102.22
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_l3ab; mkdir -p $OUT
export LOOM_HOG="off (NO_HOG)"   # setup_loom_hosts.sh: no hosthog claim (owner 10-24: other users need amy/rose)
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./ce_colln '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "L3AB FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "L3AB FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $SW/csrs $PQ/ptdma_q.ko.k7.2.6 $PQ/ptdma_q.ko.k7.2.2 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
declare -A BOOT
boots() { local h; for h in $ALL; do BOOT[$h]=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null); done; }
alive() {   # <tag>: 1 if a host is gone or rebooted
    local h b bad=0
    for h in $ALL; do
        b=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cat /proc/sys/kernel/random/boot_id" 2>/dev/null)
        [ -n "$b" ] && [ "$b" = "${BOOT[$h]}" ] || { echo "HOST RESET $h after $1 ($(date -u +%T); boot id '${BOOT[$h]}' -> '$b')"; bad=1; }
    done
    return $bad
}
setup() {   # <tag>: all three SETUP OK (V80 none)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $LOOM_IMG none $ALL > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 3 ] && return 0
        cp $OUT/setup_$1.log $OUT/setup_$1.try$try.log
    done
    return 1
}
declare -A LASTL=()   # per host "PSN drops retrans STRM down" at the last reading (counters run since the card's setup)
after() {   # <tag>: csrs + nstats of all three cards; returns 1 on loss (counters grew), a drain (207 != 0) or unreadable state
    local tag=$1 h out c cur bad=0
    for h in $ALL; do
        c=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo ./csrs 207 137 208" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')
        timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > $OUT/$tag.nstats_$h.txt
        out=$(grep -E '^(ROCE (RX|TX)|IBV RX|PSN|Retrans|STRM)' $OUT/$tag.nstats_$h.txt | tr '\n' ' ')
        echo "$tag $h: csrs $c| $out" >> $OUT/after.log
        cur=$(echo "$out" | sed -n 's/.*PSN drop cnt: \([0-9]*\) Retrans cnt: \([0-9]*\) STRM down: \([0-9]*\).*/\1 \2 \3/p')
        if [ -z "$cur" ]; then bad=1; echo "  LOSS? nstats unreadable at $tag on $h: $out"
        elif [ "$cur" != "${LASTL[$h]:-0 0 0}" ]; then bad=1; echo "  LOSS at $tag on $h: PSN drop/retrans/STRM $cur (was ${LASTL[$h]:-0 0 0})"; fi
        [ -n "$cur" ] && LASTL[$h]="$cur"
        echo "$c" | grep -qE '(^| )207=0 ' || { bad=1; echo "  DRAIN at $tag on $h: csrs $c"; }
    done
    return $bad
}
declare -A SWD=() SWC=()
swc() {   # <tag>: N8550 counters of the three ports; prints the growth of output discards (toward the card) and input CRC
    local f=$OUT/$1.switch.txt h d c s=""
    timeout 60 ssh -o ConnectTimeout=15 -n christina.dos.cit.tum.de "sudo python3 $X/switch/console.py --wait 4 'show interface 100gigaethernet ${SWP[amy]}' 'show interface 100gigaethernet ${SWP[rose]}' 'show interface 100gigaethernet ${SWP[clara]}'" > $f 2>&1
    for h in $ALL; do
        read -r d c <<< "$(awk -v p="${SWP[$h]}" '{gsub(/\r/,"")} index($0, p" "){q=1} index($0, "100gigaethernet") && !index($0, p" "){q=0} q && /^ +Buffers Purged/{split($NF,a,"/"); od=a[2]} q && /^ +CRC/{split($3,a,"/"); crc=a[2]} END{print od+0, crc+0}' $f)"
        [ -n "${SWD[$h]:-}" ] && s+="$h discards +$((d - SWD[$h])) CRC +$((c - SWC[$h])); "
        SWD[$h]=$d; SWC[$h]=$c
    done
    echo "$s"
}
PORT=30000
point() {   # <tag> <c> <s> <args>: one 3-rank point, then boot ids, csrs, nstats, switch; stops the script on any anomaly
    local tag=$1 c=$2 s=$3 a=$4 r h sp=(); PORT=$((PORT + 10))
    local L=$OUT/${tag}_${c}_$s; r=0
    for h in $ALL; do
        local u="--engine ptdma --ptq $DEV --ptq-user"; [ $h = clara ] && u="--engine ptdma --ptq $DEV"
        on $h "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_colln --rank $r --ranks 3 --hosts $HOSTS3 $u $a --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = 2 ] || sleep 4; r=$((r + 1))
    done
    wait ${sp[@]}
    local ok=1; for r in 0 1 2; do grep -q 'COLLN PASS' $L.r$r.log || ok=0; done
    alive ${tag}_${c}_$s || { echo "L3AB STOPPED: host reset during ${tag} $c $s"; exit 1; }
    local sw; sw=$(swc ${tag}_${c}_$s)
    echo "$tag $c $s: $(cat $L.r*.log | grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|verify:' | sed 's/ (us per collective, 10 runs, median \[min max\])//; s/pieces seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(cat $L.r*.log | grep -hoE 'COLLN PASS|FAIL[^\n]*|TIMEOUT[^\n]*' | tr '\n' ' ')| switch: $sw$([ $ok = 1 ] || echo ' POINT FAILED')"
    after ${tag}_${c}_$s || ok=0
    [ $ok = 1 ] || { echo "L3AB STOPPED at $tag $c $s ($(date -u +%T)): failed, loss or drain; cards left as they are"; exit 1; }
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
declare -A LX=([w16]="--acked-step --flag-in-data --window 16" [w32]="--acked-step --flag-in-data --window 32")
ROUNDS=${ROUNDS:-2}

echo "== $(date -u +%T) Loom image on amy, rose, clara ($LOOM_IMG), 3 ranks, window 16 vs 32 A/B"
boots; echo "boot ids: amy ${BOOT[amy]} rose ${BOOT[rose]} clara ${BOOT[clara]}" | tee $OUT/boot_ids.txt
setup loom || { echo "L3AB FAILED: Loom setup"; exit 1; }
alive setup || { echo "L3AB STOPPED: host reset during setup"; exit 1; }
ptq claim > $OUT/ptq_claim.log 2>&1; PTQ=1
[ "$(ls -d $DEV 2>/dev/null)" = $DEV ] || { echo "L3AB FAILED: no $DEV on clara"; exit 1; }
after setup > /dev/null || { echo "L3AB FAILED: counters not clean after setup"; exit 1; }
swc setup > /dev/null
echo "== $(date -u +%T) A/B window 16 vs 32, 3 ranks, $COLLS at $SIZES, $ROUNDS rounds"
for r in $(seq 1 $ROUNDS); do for c in $COLLS; do for s in $SIZES; do
    for v in $(rot $((r + 1)) w16 w32); do point ${v}_r$r $c $s "${LX[$v]}"; done
done; done; done
echo "== $(date -u +%T) all points clean"
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup back || echo "L3AB WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "L3AB DONE $(date -Is) $OUT"
