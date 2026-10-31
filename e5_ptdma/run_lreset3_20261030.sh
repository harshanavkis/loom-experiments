#!/usr/bin/env bash
# run_lreset3_20261030.sh (2026-10-30 12:00, owner away: "make sure the issues we reproduced with 2 ranks are gone"): copy of
# run_lreset2 for loom-switch-f6m (F1-F6 + RDMA_MEM_SHIFT 0), plus the N8550 counters of amy (1/0/12) and rose (1/0/9)
# before and after every point (christina console.py): output discards = frames the switch dropped toward that card.
# run_lreset2_20261030.sh (2026-10-30 07:10, owner: "F6: 6xA + 3xB"; copy of run_lreset_20261030.sh, which on rxq8k froze
# A_try1 (drain guard engaged, hosts survived), other 5 clean): the same cases on loom-switch-f6 (+ HLS retransmission fix
# F1-F6: a loss should be retransmitted, not freeze), SEQ order, FULL nstats (incl. ARP RX/TX) saved after every point.
# Original header:
# run_lreset_20261030.sh (2026-10-30, owner: "Run now on rxq8k"): deliberately reproduce the 2-rank Loom cases that reset
# BOTH amy and rose, on loom-switch-rxq8k (rx FIFO 8192, 6-bit retransmitter slots, no card cap, ingress drain guard CSR 208
# = 10 ms; NOT the HLS retransmission fix). Each case is the FIRST traffic after a fresh setup + ptq claim:
#   A = the 10-28 07:38 case (run_lwin_20261028.sh first point): ce_colln (build_ackstep) ag 16 MiB --window 32
#       --acked-step --flag-in-data, 11 runs, amy rank 0, rose rank 1
#   B = the 10-28 06:11 case (run_loomdiag_20261028.sh first point "both"): ce_remote --bidir 16 MiB x 11, both sending,
#       unpaced, amy server, rose client
# TRIES (3) x {A, B}, order alternating per try. After every point: nstats (PSN drop / retrans / STRM down), csrs 207 (drain
# cycles; nonzero = the guard dropped data), 137 (dropped messages), 208 (threshold), boot ids (a changed id or a dead host =
# RESET -> the script stops; recover with ~/loom-experiments/e1/recover_u280.sh). bench_env on, cores 32-35 node 1, no hosthog
# (as lwin / loomdiag). -> e5_ptdma/<time>_lreset/; prints LRESET DONE.
#   tmux new-session -d -s lreset "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_lreset_20261030.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_lreset_20261030.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit}
CEA=$C/examples/loom_ce/sw/build_ackstep      # ce_colln (as lwin)
CE=$C/examples/loom_ce/sw/build               # ce_remote (as loomdiag)
SW=$C/examples/loom_switch/sw/build
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
SEQ=${SEQ:-A B A A B A A B A}
ALL="amy rose"; HOSTS=131.159.102.20,131.159.102.21
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_lreset3; mkdir -p $OUT
export LOOM_HOG="off (NO_HOG)"   # setup_loom_hosts.sh: no hosthog claim (owner 10-24: other users need amy/rose)
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_colln|ce_remote) '"; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
}
trap cleanup EXIT
trap 'echo "LRESET3 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "LRESET3 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CEA/ce_colln $CE/ce_remote $SW/csrs $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CEA/ $h.dos.cit.tum.de:$CEA/; rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done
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
setup() {   # <tag>: both SETUP OK, then the ptq claim
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $LOOM_IMG none $ALL > $OUT/setup_$1.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$1.log | sed "s/^/setup $1: /"
        ! grep -q FAILED $OUT/setup_$1.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$1.log)" = 2 ] && { ptq claim > $OUT/ptq_$1.log 2>&1; PTQ=1; return 0; }
        cp $OUT/setup_$1.log $OUT/setup_$1.try$try.log
    done
    return 1
}
after() {   # <tag> <L>: csrs + nstats of both cards; returns 1 on loss or a drain
    local h out c bad=0
    for h in $ALL; do
        c=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "cd $SW && sudo ./csrs 207 137 208" 2>/dev/null | awk '/^[0-9]+ /{printf "%s=%s ", $1, $NF}')
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|IBV RX|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "$1 $h: csrs $c| $out" >> $OUT/after.log
        timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" 2>&1 | sed 's/\x1b\[[0-9;]*m//g' > $OUT/$1.nstats_$h.txt
        echo "  $h ARP: $(grep -E '^ARP (RX|TX)' $OUT/$1.nstats_$h.txt | tr '\n' ' ')"
        echo "  $h: csrs $c| $(echo "$out" | grep -oE 'PSN drop cnt: [0-9]+ Retrans cnt: [0-9]+ STRM down: [0-9]+')"
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 STRM down: 0' || bad=1
        echo "$c" | grep -qE '(^| )207=0 ' || bad=1
    done
    return $bad
}
swc() {   # <file>: N8550 counters of amy's and rose's ports; prints "amy_outdisc rose_outdisc amy_crc rose_crc"
    timeout 60 ssh -o ConnectTimeout=15 -n christina.dos.cit.tum.de "sudo python3 $X/switch/console.py --wait 4 'show interface 100gigaethernet 1/0/12' 'show interface 100gigaethernet 1/0/9'" > $1 2>&1
    awk '{gsub(/\r/,"")} /1\/0\/12/{p="amy"} /1\/0\/9/{p="rose"} /^ +Buffers Purged/{split($NF,a,"/"); od[p]=a[2]} /^ +CRC/{split($3,a,"/"); crc[p]=a[2]} END{print od["amy"]+0, od["rose"]+0, crc["amy"]+0, crc["rose"]+0}' $1
}
PORT=30500
caseA() {   # <L>
    local r=0 h sp=()
    PORT=$((PORT + 10))
    for h in $ALL; do
        on $h "$BENV show; cd $CEA && sudo stdbuf -oL timeout 300 $N ./ce_colln --rank $r --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV --ptq-user --acked-step --flag-in-data --window 32 --coll ag --size 16777216 --runs 11 --port $PORT" > $1.r$r.log 2>&1 &
        sp+=($!); [ $r = 1 ] || sleep 4; r=$((r + 1))
    done
    wait ${sp[@]}
    grep -q 'COLLN PASS' $1.r0.log && grep -q 'COLLN PASS' $1.r1.log
}
caseB() {   # <L>
    local sp U="--engine ptdma --ptq $DEV --ptq-user"
    PORT=$((PORT + 10))
    on amy "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --bidir-server $U --size 16777216 --reps 11 --port $PORT" > $1.server.log 2>&1 & sp=$!
    sleep 4
    on rose "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_remote --bidir-client 131.159.102.20 $U --size 16777216 --reps 11 --port $PORT" > $1.client.log 2>&1
    wait $sp
    grep -q 'BIDIR PASS' $1.server.log && grep -q 'BIDIR PASS' $1.client.log
}
echo "== $(date -u +%T) Loom image $LOOM_IMG, points $SEQ (A ag 16M w32 first, B bidir 16M unpaced first)"
boots; echo "boot ids: amy ${BOOT[amy]} rose ${BOOT[rose]}" | tee $OUT/boot_ids.txt
n=0
for v in $SEQ; do
        n=$((n + 1)); tag=${v}_$n; L=$OUT/$tag
        setup $tag || { echo "LRESET3 FAILED: setup $tag"; exit 1; }
        alive setup_$tag || { echo "LRESET3 STOPPED: host reset"; exit 1; }
        read -r d0a d0r c0a c0r <<< "$(swc $L.switch_pre.txt)"
        echo "-- $(date -u +%T) $tag: first traffic after setup"
        case$v $L && ok=PASS || ok=FAIL
        read -r d1a d1r c1a c1r <<< "$(swc $L.switch_post.txt)"
        alive $tag || { echo "LRESET3 STOPPED: host reset during $tag"; exit 1; }
        if [ $v = A ]; then res=$(grep -hE '^rank [0-9] ag [0-9]+ B' $L.r*.log | sed 's/ (us per collective.*median/ median/' | tr '\n' ' ')
        else res="into amy $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.server.log | tail -3 | tr '\n' ' ')| into rose $(sed -nE 's/^ok +copy [0-9]+: in [0-9]+ B landed [0-9.]+ us after its first data \(([0-9.]+) GB\/s\).*/\1/p' $L.client.log | tail -3 | tr '\n' ' ')"; fi
        echo "$tag $ok: $res | switch: output discards toward amy +$((d1a - d0a)) rose +$((d1r - d0r)), CRC amy +$((c1a - c0a)) rose +$((c1r - c0r))"
        after $tag $L || echo "  $tag: LOSS OR DRAIN"
        ptq release > /dev/null 2>&1; PTQ=0
done
echo "== $(date -u +%T) back to the standard Loom image"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM none $ALL > $OUT/setup_back.log 2>&1; grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "LRESET3 DONE $(date -u +%T) $OUT"
