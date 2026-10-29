#!/usr/bin/env bash
# 2026-10-27 (owner: "see why 3 rank gap is the problem"): the validation model predicts 3-rank ag/a2a/rs/ar_ring from
# 1 MiB 10-22% too fast for both systems; per card the 3-rank runs move 9.85 (Loom) / 9.0 (RDMA) GB/s each way against
# 10.7 at 2 ranks and 12.1 for the 3-rank bc (computed from Fig 9's data). The probe "shift" (ce_colln / rdma_colln
# build_shift: every rank sends S to the next and waits for the previous; at 2 ranks = ag) separates the causes:
#   shift3   amy -> rose -> clara -> amy: every card sends to one peer and receives from another, no receiver with two
#            senders, no reduction
#   shift3r  the other ring direction (amy -> clara -> rose -> amy): a slow link direction shows in one of the two
#   ag3      the Fig 9 all-gather (two senders per receiver)
#   ag2      amy, rose (= shift at 2 ranks; the 10.7 GB/s reference)
# Interleaved per size (rotated order). Same images, flags and procedures as Fig 9: Loom loom-switch-stamp, --acked-step
# --flag-in-data (as run_lstep_20261025.sh: one setup, one ptq claim, block order, sizes ascending, warm-up points at
# 4 KiB first); RDMA perf_rdma-stamp-noila, hoststepf (--host --acked-step --cmd-guard 16 --flag-in-data), a fresh setup +
# one-way warm-up on all three pairs per point (as run_coll3.sh PERPOINT=1). nstats after every point, a redo on any loss.
# bench_env on all three, numactl -C 32-35 -m 1, no hosthog (NO_HOG), ports from 30000.
#   tmux new-session -d -s shift3 "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_shift3_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_shift3.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit
RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit
CE=$C/examples/loom_ce/sw/build_shift; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_shift
TW=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp   # bidir_rdma for the warm-up (as run_coll3.sh)
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
PARTS=${PARTS:-loom rdma}
LSIZES=${LSIZES:-1048576 4194304 16777216}; RSIZES=${RSIZES:-4194304 16777216}
PROBES="shift3 shift3r ag3 ag2"
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_shift3; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose clara"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-90} amy rose || { echo "SHIFT3 FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_colln|rdma_colln|bidir_rdma) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "SHIFT3 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "SHIFT3 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $T/rdma_colln $TW/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $T/ $h.dos.cit.tum.de:$T/; rsync -a $TW/ $h.dos.cit.tum.de:$TW/; done

declare -A LASTL=()
setup() {   # <u280 image> <tag>: all three SETUP OK (V80 none); the RoCE counters restart
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 3 ] && { LASTL=(); return 0; }
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
nst() {   # <tag> <hosts...>: returns 1 if PSN drop, Retrans or STRM down grew since the last reading (or unreadable)
    local tag=$1 h out cur bad=0; shift
    for h in "$@"; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $tag $h: $out" >> $OUT/nstats.log
        cur=$(echo "$out" | sed -n 's/.*PSN drop cnt: \([0-9]*\) Retrans cnt: \([0-9]*\) STRM down: \([0-9]*\).*/\1 \2 \3/p')
        if [ -z "$cur" ]; then bad=1; echo "LOSS? nstats unreadable at $tag on $h: $out"
        elif [ "$cur" != "${LASTL[$h]:-0 0 0}" ]; then bad=1; echo "LOSS at $tag on $h: $out (was ${LASTL[$h]:-0 0 0})"; fi
        [ -n "$cur" ] && LASTL[$h]="$cur"
    done
    return $bad
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=30000
run() {   # <tag> <c> <s> <dir> <bin> <pass regex> <delay> <rank hosts "h0 h1 [h2]"> <args per rank...>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 pass=$6 dl=$7 r h hosts="" sp=(); local -a ord=($8); shift 8; local -a a=("$@"); local n=${#ord[@]}
    PORT=$((PORT + 10))
    for h in ${ord[@]}; do hosts+="${hosts:+,}${IP[$h]}"; done
    local L=$OUT/${tag}_${c}_$s
    for ((r = 0; r < n; r++)); do h=${ord[$r]}
        on $h "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin --rank $r --ranks $n --hosts $hosts ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = $((n - 1)) ] || sleep $dl
    done
    wait ${sp[@]}
    local ok=1; for ((r = 0; r < n; r++)); do grep -qE "$pass" $L.r$r.log || ok=0; done
    nst ${tag}_${c}_$s ${ord[@]} || ok=0
    echo "$tag $c $s [${ord[*]}]: $(cat $L.r*.log | grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|words wrong' | sed 's/ (us per collective, 10 runs, median \[min max\])//' | tr '\n' ' ') $(cat $L.r*.log | grep -hoE "$pass|FAIL[^\n]*|TIMEOUT[^\n]*" | tr '\n' ' ')$([ $ok = 1 ] || echo ' POINT FAILED')"
    [ $ok = 1 ]
}
# probe -> collective, rank hosts
declare -A PC=([shift3]=shift [shift3r]=shift [ag3]=ag [ag2]=ag)
declare -A PH=([shift3]="amy rose clara" [shift3r]="amy clara rose" [ag3]="amy rose clara" [ag2]="amy rose")
UU="--engine ptdma --ptq $DEV --ptq-user"; UI="--engine ptdma --ptq $DEV"; LF="--acked-step --flag-in-data"
RF="--host --acked-step --cmd-guard 16 --flag-in-data"
lpoint() {   # <probe> <s> [tag]: Loom (clara submits by ioctl)
    local h args=(); for h in ${PH[$1]}; do [ $h = clara ] && args+=("$UI $LF") || args+=("$UU $LF"); done
    run ${3:-loom_$1} ${PC[$1]} $2 $CE ce_colln 'COLLN PASS' 4 "${PH[$1]}" "${args[@]}"
}
warm3() {   # one-way bidir_rdma 16 MiB x3 on every pair, each direction (not measured), as run_coll3.sh
    local hs hc d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for pr in "amy rose" "amy clara" "rose clara"; do set -- $pr; hs=$1; hc=$2
        for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
            on $hs "cd $TW && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" >> $OUT/warm.log 2>&1 & local sp=$!
            sleep 4
            timeout 130 ssh -o ConnectTimeout=15 -n $hc.dos.cit.tum.de "cd $TW && sudo timeout 110 $N ./bidir_rdma --client ${IP[$hs]} $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
            wait $sp
        done
    done
}
rpoint() {   # <probe> <s> <try>: fresh setup + warm-up, the point; 2 = setup failed
    setup $RDMA_IMG rdma_${1}_${2}_$3 || return 2
    warm3; nst rdma_warm_${1}_${2}_$3 $ALL > /dev/null || echo "warm-up before $1 $2 saw a loss (point still measured)"
    local h args=(); for h in ${PH[$1]}; do args+=("$RF"); done
    run rdma_$1$([ $3 -gt 1 ] && echo _try$3) ${PC[$1]} $2 $T rdma_colln 'RDMA COLLN PASS' 6 "${PH[$1]}" "${args[@]}"
}

fails=0
if has loom; then
    echo "== $(date -u +%T) Loom image ($LOOM_IMG)"
    setup $LOOM_IMG loom || { echo "SHIFT3 FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    for p in ag2 ag3 shift3 shift3r; do lpoint $p 4096 warm_$p || { echo "SHIFT3 FAILED: Loom warm-up point $p"; exit 1; }; done
    n=0
    for s in $LSIZES; do
        for p in $(rot $n $PROBES); do lpoint $p $s || lpoint $p $s loom_${p}_redo || { fails=$((fails + 1)); echo "SHIFT3 WARN: Loom $p $s failed twice"; }; done
        n=$((n + 1))
    done
    ptq release; PTQ=0
fi
if has rdma; then
    echo "== $(date -u +%T) RDMA, a fresh setup per point ($RDMA_IMG)"
    n=0
    for s in $RSIZES; do
        for p in $(rot $n $PROBES); do
            rpoint $p $s 1; rc=$?
            [ $rc = 2 ] && { echo "SHIFT3 FAILED: RDMA setup before $p $s"; exit 1; }
            if [ $rc != 0 ]; then
                echo "== $p $s failed or lost packets -> one fresh setup + redo"
                rpoint $p $s 2; rc=$?
                [ $rc = 2 ] && { echo "SHIFT3 FAILED: RDMA setup before $p $s"; exit 1; }
                [ $rc = 0 ] || { fails=$((fails + 1)); echo "SHIFT3 WARN: RDMA $p $s failed again"; }
            fi
        done
        n=$((n + 1))
    done
fi
echo "== $(date -u +%T) $fails points failed twice; back to the standard Loom image"; setup $U280_LOOM back || echo "SHIFT3 WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "SHIFT3 DONE $(date -Is) $OUT"
