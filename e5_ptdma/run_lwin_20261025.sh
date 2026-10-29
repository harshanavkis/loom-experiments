#!/usr/bin/env bash
# 2026-10-25 night (owner: "do it"): does Loom's card-wide send window (TX_CTL, 16 packets after a setup) cost Loom at 3
# ranks? RDMA keeps 16 packets per QP (rdma_flow), 32 per card at 3 ranks; Loom 16 per card. 3 ranks, Loom as in
# run_lstep_20261025.sh (--acked-step --flag-in-data; bc also --ack-store), the window written explicitly by every run
# (ce_colln --window P; it stays until the next setup), interleaved per point, ROUNDS rounds:
#   w16   --window 16 (the setup's value, all Loom runs so far)        w32   --window 32 (= RDMA's 2 QPs x 16)
# ag a2a rs bc x 16 KiB .. 1 MiB. nstats after every point (no growth allowed, else one redo). Cards end on the standard image.
#   bash ~/loom-experiments/e5_ptdma/run_lwin_20261025.sh   (on clara, in tmux) -> e5_ptdma/<time>_lwin/, prints LWIN DONE
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build_ackstep
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
ROUNDS=${ROUNDS:-2}
COLLS=${COLLS:-ag a2a rs bc}; SIZES=${SIZES:-16384 65536 262144 1048576}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_lwin; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
ALL="amy rose clara"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-90} amy rose || { echo "LWIN FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "LWIN FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "LWIN FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $PQ/ptdma_q.ko.k7.2.6 $PQ/ptdma_q.ko.k7.2.2 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: all three SETUP OK (V80 none)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 3 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
declare -A LASTL=()   # per host "PSN drops retrans STRM down" at the last reading (counters run since the card's setup)
nst() {   # <tag> <hosts...>: nstats; returns 1 if PSN drop, Retrans or STRM down grew since the last reading (or unreadable)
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
run() {   # <tag> <c> <s> <rank hosts "h0 h1 [h2]"> <args per rank...>: one point, then nstats of its hosts
    local tag=$1 c=$2 s=$3 r h hosts="" sp=(); local -a ord=($4); shift 4; local -a a=("$@"); local n=${#ord[@]}; PORT=$((PORT + 10))
    for h in ${ord[@]}; do hosts+="${hosts:+,}${IP[$h]}"; done
    local L=$OUT/${tag}_${c}_$s
    for ((r = 0; r < n; r++)); do h=${ord[$r]}
        on $h "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_colln --rank $r --ranks $n --hosts $hosts ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = $((n - 1)) ] || sleep 4
    done
    wait ${sp[@]}
    local ok=1; for ((r = 0; r < n; r++)); do grep -q 'COLLN PASS' $L.r$r.log || ok=0; done
    nst ${tag}_${c}_$s ${ord[@]} || ok=0
    echo "$tag $c $s [${ord[*]}]: $(cat $L.r*.log | grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|verify:' | sed 's/ (us per collective, 10 runs, median \[min max\])//; s/pieces seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(cat $L.r*.log | grep -hoE 'COLLN PASS|FAIL[^\n]*|TIMEOUT[^\n]*' | tr '\n' ' ')$([ $ok = 1 ] || echo ' POINT FAILED')"
    [ $ok = 1 ]
}
UU="--engine ptdma --ptq $DEV --ptq-user"; UI="--engine ptdma --ptq $DEV"
declare -A LX=([w16]="--window 16" [w32]="--window 32")
point() {   # <ranks 2|3> <tag> <c> <s> <variant args>
    if [ $1 = 3 ]; then run $2 $3 $4 "amy rose clara" "$UU $5" "$UU $5" "$UI $5"; else run $2 $3 $4 "amy rose" "$UU $5" "$UU $5"; fi
}

echo "== $(date -u +%T) Loom image on amy, rose, clara ($LOOM_IMG)"
setup $LOOM_IMG loom || { echo "LWIN FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
fails=0; n=0
for rd in $(seq 1 $ROUNDS); do
    echo "== $(date -u +%T) round $rd: 3 ranks, w16 / w32 interleaved"
    for c in $COLLS; do for s in $SIZES; do
        base="--acked-step --flag-in-data"; [ $c = bc ] && base="$base --ack-store"
        for v in $(rot $n w16 w32); do
            point 3 ${v}_rd$rd $c $s "$base ${LX[$v]}" || point 3 ${v}_rd${rd}_redo $c $s "$base ${LX[$v]}" || { fails=$((fails + 1)); echo "LWIN WARN: $v rd$rd $c $s failed twice"; }
        done
        n=$((n + 1))
    done; done
done
echo "== $(date -u +%T) Loom done, $fails points failed twice"
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "LWIN WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-1h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "LWIN DONE $(date -Is) $OUT"
