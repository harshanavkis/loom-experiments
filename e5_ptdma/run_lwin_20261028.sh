#!/usr/bin/env bash
# 2026-10-28 (owner: "find Loom's both-way limit"): Loom stays at 10.7 GB/s per direction both ways (ag 16 MiB, 2 ranks)
# with its window at 16 or 32 while one way runs 12.4. STEP-PACED only (ce_colln --acked-step --flag-in-data, the Fig 9
# variant stepfid); unpaced both-way pushes (ce_remote --bidir) reset amy + rose twice (10-27 16:15, 10-28 06:11).
# Image loom-switch-w32 (rdma_flow 32 per QP), ce_colln build_ackstep (as 20261028_0550_lstep), amy rank 0, rose rank 1,
# user-mode PTDMA, bench_env on, cores 32-35 node 1, ports from 30100. Points, ROUNDS rounds, order rotated per round:
#   warm-up (07:50 change, after the 07:38 double reset): bc 4 KiB..1 MiB, ag 4 KiB..4 MiB ascending, window 16
#   ag 16 MiB at Loom --window 16 / 32 (WINS), bc 16 MiB at --window 32: one way under the same tool (reference)
#   then once each, last: ag 16 MiB at --window 64 / 0 (LATE; 0 = no Loom limit, rdma_flow's 32 per QP remains)
# Per point on both cards: csrs (switch counter words, sw/build/csrs) before and after, stamps armed before and dumped
# after (last 4096 events per point), nstats after (0 PSN drop / retrans / STRM down required, else one redo).
# -> e5_ptdma/<time>_lwin/<pt>.{r0,r1}.log, .csrs_{pre,post}_<host>.txt, .stamps_<host>.tsv, .counts_<host>.txt; prints LWIN DONE.
#   tmux new-session -d -s lwin "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_lwin_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_lwin_20261028.log"
set -u
X=/home/harshanavkis/loom-experiments
C=/scratch/harshanavkis/loom-proj/Coyote; source $X/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-w32/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build_ackstep
SW=$C/examples/loom_switch/sw/build
PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=$X/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11; ROUNDS=${ROUNDS:-2}
WINS=${WINS:-16 32}
ALL="amy rose"; HOSTS=131.159.102.20,131.159.102.21
# switch counter words (loom_ctrl.sv map): rx 14/15/24/26/30/31/36/41-44/47, cycles 48, tx 66-70, sq_wr 72-75, shell host
# DMA 81-84, ingress 88-108, loom_rx/ingress/shell/MMU/gets 112-143 and their longest runs 144-175
WORDS="14 15 24 26 30 31 36 41 42 43 44 47 48 66 67 68 69 70 72 73 74 75 81 82 83 84 $(seq -s ' ' 88 108) $(seq -s ' ' 112 175)"
OUT=$X/e5_ptdma/$(date -u +%Y%m%d_%H%M)_lwin; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

if [ -f $X/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 90 amy rose || { echo "LWIN FAILED: hosthog"; exit 1; }; fi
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
md5sum $CE/ce_colln $SW/csrs $SW/stamps $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $SW/ $h.dos.cit.tum.de:$SW/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80 none)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
declare -A LASTL=()
nst() {   # <tag>: nstats of amy + rose; returns 1 if PSN drop, Retrans or STRM down grew since the last reading
    local tag=$1 h out cur bad=0
    for h in $ALL; do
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
PORT=30100
run() {   # <tag> <coll> <size> <window>: one point, counters + stamps around it, then nstats
    local tag=$1 c=$2 s=$3 w=$4 r h sp=(); PORT=$((PORT + 10))
    local L=$OUT/$tag
    for h in $ALL; do on $h "cd $SW && sudo ./csrs $WORDS" > $L.csrs_pre_$h.txt 2>&1; on $h "cd $SW && sudo ./stamps arm" > /dev/null 2>&1; done
    r=0; for h in $ALL; do
        on $h "$BENV show; cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_colln --rank $r --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV --ptq-user --acked-step --flag-in-data --window $w --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = 1 ] || sleep 4; r=$((r + 1))
    done
    wait ${sp[@]}
    for h in $ALL; do
        on $h "cd $SW && sudo ./csrs $WORDS" > $L.csrs_post_$h.txt 2>&1
        on $h "cd $SW && sudo ./stamps counts" > $L.counts_$h.txt 2>&1
        on $h "cd $SW && sudo ./stamps dump /tmp/stamps_lwin.tsv > /dev/null && cat /tmp/stamps_lwin.tsv" > $L.stamps_$h.tsv 2>&1
    done
    local ok=1; for r in 0 1; do grep -q 'COLLN PASS' $L.r$r.log || ok=0; done
    nst $tag || ok=0
    echo "$tag $c $s window $w: $(cat $L.r*.log | grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B' | sed 's/ (us per collective, 10 runs, median \[min max\])//' | tr '\n' ' ') $(cat $L.r*.log | grep -hoE 'COLLN PASS|FAIL[^\n]*|TIMEOUT[^\n]*' | tr '\n' ' ')$([ $ok = 1 ] || echo ' POINT FAILED')"
    [ $ok = 1 ]
}

echo "== $(date -u +%T) Loom image on amy, rose ($LOOM_IMG)"
setup $LOOM_IMG loom || { echo "LWIN FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
fails=0; S=16777216
# 07:38 run: ag 16 MiB as the FIRST point after setup + claim reset amy AND rose (as 06:11 loomdiag and testbed pitfall 7,
# 10-20); every run that started small and ascending passed. => warm-up first: bc one way, then ag both ways, ascending,
# window 16; stop on any failure (a wedge with Loom's uwin back-pressuring the host is what we suspect resets the hosts)
echo "== $(date -u +%T) warm-up (ascending, window 16)"
for p in bc:4096 bc:65536 bc:1048576 ag:4096 ag:65536 ag:1048576 ag:4194304; do
    run warm_${p%%:*}_${p##*:} ${p%%:*} ${p##*:} 16 || { echo "LWIN FAILED: warm-up $p"; exit 1; }
done
# windows above rdma_flow's 32 per QP (64, 0 = no Loom limit) can block a landing request behind a refused rdma request
# in the shared sq_wr -> riskiest, so last (LATE)
LATE=${LATE:-64 0}
for rd in $(seq 1 $ROUNDS); do
    echo "== $(date -u +%T) round $rd"
    pts="$(for w in $WINS; do echo ag:$w; done) bc:32"
    for p in $(rot $rd $pts); do
        c=${p%%:*}; w=${p##*:}; t=${c}_w${w}_r$rd
        run $t $c $S $w || run ${t}_redo $c $S $w || { fails=$((fails + 1)); echo "LWIN WARN: $t failed twice"; }
        [ $fails -ge 2 ] && { echo "LWIN FAILED: $fails points failed twice"; exit 1; }
    done
done
for w in $LATE; do
    echo "== $(date -u +%T) window $w (above rdma_flow's 32)"
    run ag_w${w}_late ag $S $w || { fails=$((fails + 1)); echo "LWIN WARN: window $w failed"; break; }
done
echo "== $(date -u +%T) done, $fails points failed twice"
ptq release; PTQ=0
for h in $ALL; do on $h "sudo journalctl -k --since '-1h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "LWIN DONE $(date -Is) $OUT"
