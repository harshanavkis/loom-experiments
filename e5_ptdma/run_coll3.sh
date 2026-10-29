#!/usr/bin/env bash
# E5 at three ranks (2026-10-19, owner: PTDMA host ranks everywhere): amy = rank 0, rose = rank 1, clara = rank 2, data in
# host memory. Loom (push) = ce_colln --engine ptdma (amy, rose: user-mode submit; clara: ioctl submit, it has no IOMMU so
# ptdma_q refuses user mode); RDMA (pull) = rdma_colln --host. Same controlled environment as run_coll2_session.sh:
# hosthog on amy/rose (never clara: shared, and this script runs there), bench_env.sh on all three (restored on EXIT with
# ptq release and hosthog release), numactl -C 32-35 -m 1 (node 1 on all three), `bench_env.sh show` first in every log,
# --runs 11 (1 warm-up + 10 timed), variants interleaved per point with the order rotated.
# PARTS (default "pairs"; then "verify3 loom rdma" once the pairs passed):
#   pairs    clara's first traffic: ptq_bench on clara (host -> host, ioctl), then ce_coll --verify amy<->clara and
#            rose<->clara (ag, a2a, rs, ar_ring, ar_direct, bc) + two result checks per pair
#   verify3  ce_colln --ranks 3 --verify: every collective at 4 KiB, 64 KiB, 1 MiB (+ bc (a) and (b))
#   loom     ce_colln --ranks 3, every collective and size: ptdma, ptdma --acked (+ bc: ackst, ackst_acked, stamp, stamp_acked)
#   rdma     RDMA image on all three; rdma_colln --ranks 3 --host [--acked]; a failed point: fresh setup of all three, 3 tries
#            PERPOINT=1 (2026-10-24, paper grade): every (point, variant) on its OWN fresh setup of all three + one-way warm-up of
#            every pair (pitfalls 1-2), nstats of all three after every point; a failure or loss -> one fresh setup + redo
#            (then WARN, go on). RVARS adds hoststaged = --host --acked --stage (the staging copy, 2026-10-24).
#   LVARS    Loom variants (default "ptdma ptdmaacked"; bc adds its ack/stamp variants)
# The U280s end on the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_coll3.sh      (on clara, in tmux)  -> e5_ptdma/<time>_coll3/
set -u
# 2026-10-24 (owner: test --post-lock first): wait while ~/loom-experiments/WAIT_LOCK4 exists (run_lock4_20261024.sh removes it)
[ -f /home/harshanavkis/loom-experiments/WAIT_LOCK4 ] && echo "== $(date -u +%T) waiting for the post-lock test (WAIT_LOCK4)"
while [ -f /home/harshanavkis/loom-experiments/WAIT_LOCK4 ]; do sleep 30; done
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
HOSTS3=131.159.102.20,131.159.102.21,131.159.102.22
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
PARTS=${PARTS:-pairs}
LOOM_IMG=${LOOM_IMG:-$U280_LOOM}   # 2026-10-23: the Loom image under test (default the standard one)
RDMA_IMG=${RDMA_IMG:-$U280_RDMA}   # 2026-10-23: the RDMA image under test (default the standard one)
LVARS=${LVARS:-ptdma ptdmaacked}
PERPOINT=${PERPOINT:-0}
RVARS=${RVARS:-hostacked}   # 2026-10-19 owner: acked only (rdma_colln --host without acks wedges at 3 ranks); "host hostacked" for both
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_coll3; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose clara"

# ---- exclusive amy/rose, stable environment on all three, restored on any exit ----
# 2026-10-24 (owner: someone else needs the hosts): no hosthog while ~/loom-experiments/NO_HOG exists; LOOM_HOG set
# so that setup_loom_hosts.sh does not claim either
if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-180} amy rose || { echo "COLL3 FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    # ranks still running on the hosts (an interrupted pair/trio: only the local ssh dies) hold the card and block setups
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln|rdma_coll|rdma_colln) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "COLL3 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "COLL3 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_coll $CE/ce_colln $T/rdma_colln $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $PQ/ptdma_q.ko.k7.2.2 $PQ/ptq_bench $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: all three SETUP OK (V80s not used: '-')
    local try
    for try in 1 2 3; do   # 3 (2026-10-28: amy's JTAG programming hung twice in a row, then worked)
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 3 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=31000
pair() {   # <tag> <server host> <client host> <c> <s> <args srv> <args cli>: ce_coll, Loom
    local tag=$1 hs=$2 hc=$3 c=$4 s=$5 as=$6 ac=$7; PORT=$((PORT + 10)); local L=$OUT/${tag}_${hs}_${hc}_${c}_$s
    on $hs "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_coll --server $as --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on $hc "$BENV show; cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_coll --client ${IP[$hs]} $ac --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $hs-$hc $c $s: $(grep -hE 'verify:|result words wrong' $L.r0.log $L.r1.log | sed 's/blocks seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(grep -hoE 'COLL PASS|FAIL[^\n]*' $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -q 'COLL PASS' $L.r0.log && grep -q 'COLL PASS' $L.r1.log
}
trio() {   # <tag> <c> <s> <bin dir> <bin> <args amy> <args rose> <args clara> <pass regex> <delay>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 dl=${10}; local -a a=("$6" "$7" "$8"); local pass=$9 r h sp=(); PORT=$((PORT + 10))
    local L=$OUT/${tag}_${c}_$s; r=0
    for h in $ALL; do
        on $h "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin --rank $r --ranks 3 --hosts $HOSTS3 ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); r=$((r + 1)); [ $h = clara ] || sleep $dl
    done
    wait ${sp[@]}
    echo "$tag $c $s: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|verify:' $L.r0.log $L.r1.log $L.r2.log | sed 's/(us per collective, //; s/pieces seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log $L.r2.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log && grep -qE "$pass" $L.r2.log
}
UU="--engine ptdma --ptq $DEV --ptq-user"   # amy, rose
UI="--engine ptdma --ptq $DEV"              # clara (ioctl)
[ -n "${WINDOW:-}" ] && { UU="$UU --window $WINDOW"; UI="$UI --window $WINDOW"; }   # 2026-10-23: Loom ack window (TX_CTL) per card

if has pairs || has verify3 || has verify3f || has loom; then
    echo "== $(date -u +%T) Loom image on amy, rose, clara"
    setup $LOOM_IMG loom || { echo "COLL3 FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    [ "$(ls -d $DEV 2>/dev/null)" = $DEV ] || { echo "COLL3 FAILED: no $DEV on clara"; exit 1; }
fi
if has pairs; then
    echo "== $(date -u +%T) ptq_bench on clara (host -> host, ioctl)"
    on clara "timeout 300 $N $PQ/ptq_bench --dev $DEV --sizes 1024,4096,65536,1048576 --iters 500" > $OUT/ptq_bench_clara.log 2>&1
    grep -E "^size|order|PTQ" $OUT/ptq_bench_clara.log
    grep -q "PTQ PASS" $OUT/ptq_bench_clara.log || { echo "COLL3 FAILED: ptq_bench on clara"; exit 1; }
    ok=1
    for hs in amy rose; do
        echo "== $(date -u +%T) ce_coll $hs <-> clara, --verify"
        for cs in "ag 65536" "a2a 4096" "rs 4096" "ar_ring 65536" "ar_direct 1048576" "bc 16777216"; do
            pair verify $hs clara $cs "$UU --verify --runs 3" "$UI --verify --runs 3" || ok=0
        done
        pair check $hs clara ag 1048576 "$UU --runs 3" "$UI --runs 3" || ok=0
        pair check $hs clara ar_ring 65536 "$UU --runs 3" "$UI --runs 3" || ok=0
    done
    [ $ok = 1 ] || { echo "COLL3 FAILED: pairs"; exit 1; }
    echo "== $(date -u +%T) PAIRS PASS"
fi
if has verify3f; then   # 2026-10-25: --flag-in-data, the flag (last word) must not arrive before the data (first word)
    echo "== $(date -u +%T) ce_colln --ranks 3 --verify --flag-in-data"
    ok=1
    for c in $COLLS; do for s in 4096 65536 1048576; do
        trio verify3f $c $s $CE ce_colln "$UU --verify --flag-in-data" "$UU --verify --flag-in-data" "$UI --verify --flag-in-data" 'COLLN PASS' 4 || ok=0
    done; done
    [ $ok = 1 ] || { echo "COLL3 FAILED: verify3f"; exit 1; }
fi
if has verify3; then
    echo "== $(date -u +%T) ce_colln --ranks 3 --verify"
    ok=1
    for c in $COLLS; do for s in 4096 65536 1048576; do
        trio verify3 $c $s $CE ce_colln "$UU --verify" "$UU --verify" "$UI --verify" 'COLLN PASS' 4 || ok=0
    done; done
    for x in ack-store stamp; do for s in 4096 1048576; do
        trio verify3_$x bc $s $CE ce_colln "$UU --$x --verify" "$UU --$x --verify" "$UI --$x --verify" 'COLLN PASS' 4 || ok=0
    done; done
    [ $ok = 1 ] || { echo "COLL3 FAILED: verify3"; exit 1; }
fi
declare -A LX=([ptdma]="" [ptdmaacked]="--acked" [ackst]="--ack-store" [ackst_acked]="--ack-store --acked" [stamp]="--stamp" [stamp_acked]="--stamp --acked"
              [ptdmaackedfid]="--acked --flag-in-data")   # fid: 2026-10-25 flag in the data's last 8 B, no signal (icrc 64 B drop)
LBCX=${LBCX-"ackst ackst_acked stamp stamp_acked"}   # bc's extra Loom variants (a)/(b); LBCX="" for none
if has loom; then
    echo "== $(date -u +%T) Loom (push), 3 ranks"
    n=0
    for c in $COLLS; do for s in $SIZES; do
        vs="$LVARS"; [ $c = bc ] && vs="$vs $LBCX"
        for v in $(rot $n $vs); do
            trio $v $c $s $CE ce_colln "$UU ${LX[$v]}" "$UU ${LX[$v]}" "$UI ${LX[$v]}" 'COLLN PASS' 4 \
              || trio ${v}_retry $c $s $CE ce_colln "$UU ${LX[$v]}" "$UU ${LX[$v]}" "$UI ${LX[$v]}" 'COLLN PASS' 4
        done
        n=$((n + 1))
    done; done
fi
if [ $PTQ = 1 ]; then ptq release; PTQ=0; fi
declare -A RX=([host]="--host" [hostacked]="--host --acked" [hoststaged]="--host --acked --stage" [hoststep]="--host --acked-step" [hoststagedstep]="--host --acked-step --stage"
          [hoststepg]="--host --acked-step --cmd-guard 8" [hoststagedstepg]="--host --acked-step --stage --cmd-guard 8"   # g: 2026-10-25 command-FIFO guard
          [hoststepgs]="--host --acked-step --cmd-guard 16 --sig16" [hoststagedstepgs]="--host --acked-step --stage --cmd-guard 16 --sig16"   # gs: + 16 B signals (icrc 64 B drop)
          [hoststepf]="--host --acked-step --cmd-guard 16 --flag-in-data" [hoststagedstepf]="--host --acked-step --stage --cmd-guard 16 --flag-in-data")   # f: flag in the data (owner 10-25)   # step: 2026-10-24, completions once per step (existing collectives)
nst3() {   # <tag>: nstats of all three; returns 1 on any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" >> $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "LOSS at $1 on $h: $out"; }
    done
    return $bad
}
warm3() {   # one-way bidir_rdma 16 MiB x3 on every pair, each direction (not measured)
    local hs hc d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for pr in "amy rose" "amy clara" "rose clara"; do set -- $pr; hs=$1; hc=$2
        for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
            on $hs "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
            sleep 4
            timeout 130 ssh -o ConnectTimeout=15 -n $hc.dos.cit.tum.de "cd $T && sudo timeout 110 $N ./bidir_rdma --client ${IP[$hs]} $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
            wait $sp
        done
    done
}
rpt() {   # <variant> <c> <s> <try>: fresh setup + warm-up, the point, nstats; 2 = setup failed
    setup $RDMA_IMG rdma_${1}_${2}_${3}_$4 || return 2
    warm3; nst3 rdma_warm_${1}_${2}_${3}_$4 > /dev/null || echo "warm-up before $1 $2 $3 saw a loss (point still measured)"
    trio $1$([ $4 -gt 1 ] && echo _try$4) $2 $3 $T rdma_colln "${RX[$1]}" "${RX[$1]}" "${RX[$1]}" 'RDMA COLLN PASS' 6; local rc=$?
    nst3 rdma_${1}_${2}_${3}_$4 || rc=1
    return $rc
}
if has rdma && [ $PERPOINT = 1 ]; then
    echo "== $(date -u +%T) RDMA, 3 ranks, a fresh setup per point and variant"
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n $RVARS); do
            rpt $v $c $s 1; rc=$?
            [ $rc = 2 ] && { echo "COLL3 FAILED: RDMA setup before $v $c $s"; exit 1; }
            if [ $rc != 0 ]; then
                echo "== $v $c $s failed or lost packets -> one fresh setup + redo"
                rpt $v $c $s 2; rc=$?
                [ $rc = 2 ] && { echo "COLL3 FAILED: RDMA setup before $v $c $s"; exit 1; }
                [ $rc = 0 ] || echo "COLL3 WARN: RDMA $v $c $s failed again, going on"
            fi
        done
        n=$((n + 1))
    done; done
elif has rdma; then
    echo "== $(date -u +%T) RDMA image on amy, rose, clara"
    setup $RDMA_IMG rdma || { echo "COLL3 FAILED: RDMA setup"; exit 1; }
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n $RVARS); do
            for att in 1 2 3; do
                trio $v$([ $att -gt 1 ] && echo _try$att) $c $s $T rdma_colln "${RX[$v]}" "${RX[$v]}" "${RX[$v]}" 'RDMA COLLN PASS' 6 && break
                setup $RDMA_IMG rdma_after_${v}_${c}_${s}_$att || { echo "COLL3 FAILED: RDMA re-setup"; exit 1; }
            done
        done
        n=$((n + 1))
    done; done
fi
if has rdma; then echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "COLL3 WARN: setup back failed"; fi
for h in $ALL; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | tail -4" | sed "s/^/kernel $h: /"; done
echo "COLL3 DONE $(date -Is) $OUT"
