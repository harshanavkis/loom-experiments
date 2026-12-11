#!/usr/bin/env bash
# 2026-12-11 copy for the paper rerun on loom-switch-w38arb1g (1 GiB huge pages): ce_colln from examples/loom_ce/sw/build
# (current master = build_red's source f834f24b + 515fea2d: its region file on the shell's huge page; the paper's build_ackstep
# binary puts it on 2 MiB pages, which the driver refuses under a 1 GiB-page shell). Else identical to run_lstep2_w32_20261205.sh.
# 2026-12-05 copy for TWO RANKS ONLY (PARTS="verify2 loom2"): ALL="amy rose", clara not set up (session rule: experiments on amy and rose only). Else identical to run_lstep_w32_20261028.sh.
# 2026-10-28 copy (night, window-32 images): LOPT appended to every Loom variant, e.g. LOPT="--window 32"; else as below.
# 2026-10-25 night (owner: "make sure the rdma and loom path do very similar things", "do the fixes that make loom faster"):
# the Loom side of the collectives figure (Fig 9) again, at 2 and 3 ranks, with Loom's sends waited for ONCE PER STEP
# (ce_colln --acked-step, the counterpart of rdma_colln --acked-step that the RDMA runs use; before: --acked = after every
# push) and the flag in the data's last 8 B. The broadcast in two variants, interleaved:
#   stepfid     --acked-step --flag-in-data              (bc ack = 8 B PTDMA copy, as RDMA's 8 B WRITE from a flag word)
#   stepfidst   --acked-step --flag-in-data --ack-store  (bc only: ack = 8 B CPU store through the window, E2's store path)
# RDMA is not rerun (unchanged: hoststepf in 20261025_1451_coll3 / 20261025_1806_coll2f). Loom image loom-switch-stamp,
# ce_colln from build_ackstep (c9c0adfd), amy/rose user-mode PTDMA, clara ioctl (no IOMMU). Controlled env as run_coll3.sh;
# Loom as one block per rank count (sizes ascending); nstats of the ranks' hosts after EVERY point (0 PSN drop / 0 retrans
# required, else one redo); ports from 30000 (below the ephemeral range).
#   verify3 / verify2   --verify --flag-in-data --acked-step (bc also --ack-store) at 4 KiB, 64 KiB, 1 MiB: flag never ahead
#   loom3 / loom2       every collective x size
# Cards end on the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_lstep_20261025.sh   (on clara, in tmux) -> e5_ptdma/<time>_lstep/, prints LSTEP DONE
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
CE=$C/examples/loom_ce/sw/build
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
PARTS=${PARTS:-verify3 verify2 loom3 loom2}
COLLS=${COLLS:-ag a2a rs ar_ring bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_lstep; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-90} amy rose || { echo "LSTEP FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "LSTEP FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "LSTEP FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $PQ/ptdma_q.ko.k7.2.6 $PQ/ptdma_q.ko.k7.2.2 $LOOM_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: every host of ALL SETUP OK (V80 none)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = $(echo $ALL | wc -w) ] && return 0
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
LOPT=${LOPT:-}   # 2026-10-28: extra ce_colln options for every variant (window-32 image: --window 32)
declare -A LX=([stepfid]="--acked-step --flag-in-data $LOPT" [stepfidst]="--acked-step --flag-in-data --ack-store $LOPT")
point() {   # <ranks 2|3> <tag> <c> <s> <variant args>
    if [ $1 = 3 ]; then run $2 $3 $4 "amy rose clara" "$UU $5" "$UU $5" "$UI $5"; else run $2 $3 $4 "amy rose" "$UU $5" "$UU $5"; fi
}

echo "== $(date -u +%T) Loom image on amy, rose, clara ($LOOM_IMG)"
setup $LOOM_IMG loom || { echo "LSTEP FAILED: Loom setup"; exit 1; }
ptq claim; PTQ=1
fails=0
for R in 3 2; do
    if has verify$R; then
        echo "== $(date -u +%T) verify, $R ranks: --verify --flag-in-data --acked-step (bc also --ack-store)"
        for c in $COLLS; do for s in 4096 65536 1048576; do
            vs="stepfid"; [ $c = bc ] && vs="stepfid stepfidst"
            for v in $vs; do point $R verify${R}_$v $c $s "--verify ${LX[$v]}" || { fails=$((fails + 1)); echo "LSTEP WARN: verify $R $v $c $s"; }; done
        done; done
    fi
done
[ $fails = 0 ] || { echo "LSTEP FAILED: $fails verify points failed"; exit 1; }
for R in 3 2; do
    has loom$R || continue
    echo "== $(date -u +%T) Loom, $R ranks, once-per-step waits"
    n=0
    for c in $COLLS; do for s in $SIZES; do
        vs="stepfid"; [ $c = bc ] && vs="stepfid stepfidst"
        for v in $(rot $n $vs); do
            point $R ${v}_$R $c $s "${LX[$v]}" || point $R ${v}_${R}_redo $c $s "${LX[$v]}" || { fails=$((fails + 1)); echo "LSTEP WARN: $R $v $c $s failed twice"; }
        done
        n=$((n + 1))
    done; done
done
echo "== $(date -u +%T) Loom done, $fails points failed twice"
ptq release; PTQ=0
echo "== $(date -u +%T) back to the standard Loom image"; setup $U280_LOOM back || echo "LSTEP WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-2h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "LSTEP DONE $(date -Is) $OUT"
