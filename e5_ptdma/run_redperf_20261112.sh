#!/usr/bin/env bash
# 2026-11-12 COPY of run_redloom2_20261028.sh (owner: "you can run it"): every Loom 2-rank point under perf stat (cycles, instructions, Zen3 cache fills by source: L2, L3 own CCX, other CCX, DRAM), REPS separate program starts of each point (default 8), SIZES/PROBES2 as given (use SIZES=16777216) -> are the 520 us reductions runs with more DRAM fills? Same image, binary, env otherwise.
# 2026-10-28 night copy (owner: "don't run 3 ranks in this session"; Loom 3 ranks + window 32 RESET all three hosts 20:47):
# TWO RANKS ONLY: ALL="amy rose" (clara not set up), warm-up and probes at R=2 only. Else identical to run_redloom_20261028.sh.
# 2026-10-28 evening copy (owner: "plug in the newly measured reduce times, keep it consistent"): Loom 2 ranks rs + ar_ring on
# loom-switch-icrc with --window 32 (as e5_ptdma/20261028_1737_lstep), build_red ce_colln (reduce_cpu timed in place), so the
# model takes the reductions measured in the SAME run. PARTS=loom, no 3-rank probes; output <time>_redloom.
# 2026-10-27 evening (owner: "fix the model", then the hardware measurements; no-wait DROPPED after the 16:15 host resets):
# the two inputs the model still lacks, measured WITH the per-step wait (as Fig 9), build_red binaries (reduce_cpu timed per
# call in the timed runs + the shift probe):
#   reductions in place  rs and ar_ring at 2 and 3 ranks, every size, both systems ("rank k reduce L B: n calls, median ..")
#   3-rank rate by size  shift at 3 ranks (every rank sends S to the next) and ag at 2 ranks (= shift at 2) at every size
# Same images, procedures and controls as Fig 9 (run_lstep_20261025.sh / run_coll3.sh): Loom loom-switch-stamp, one setup,
# one ptq claim, warm-up points, block order (sizes ascending); RDMA perf_rdma-stamp-noila, hoststepf (--host --acked-step
# --cmd-guard 16 --flag-in-data), a fresh setup + one-way warm-up per rank count and collective, sizes largest first;
# nstats after every point, a fresh setup + one redo on loss. bench_env on, numactl -C 32-35 -m 1, no hosthog, ports
# 30000-32700.
#   tmux new-session -d -s redshift "bash /home/harshanavkis/loom-experiments/e5_ptdma/run_redshift_20261027.sh 2>&1 | tee /home/harshanavkis/loom-experiments/e5_ptdma/run_redshift.log"
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-icrc/hw/bitstreams/cyt_top.bit}
RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit
CE=$C/examples/loom_ce/sw/build_red; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_red
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
PARTS=${PARTS:-loom}
PROBES3=""; PROBES2="rs ar_ring"
COLLS=${COLLS:-ag a2a rs ar_ring bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_redperf; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-480} amy rose || { echo "REDSHIFT FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_colln|rdma_colln|bidir_rdma) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "REDSHIFT FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "REDSHIFT FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $T/rdma_colln $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; rsync -a $T/ $h.dos.cit.tum.de:$T/; done

declare -A LASTL=()
setup() {   # <u280 image> <tag> <hosts...>: every host SETUP OK (V80 none); the RoCE counters restart
    local img=$1 tag=$2 try; shift 2
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $img none "$@" > $OUT/setup_$tag.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$tag.log | sed "s/^/setup $tag: /"
        ! grep -q FAILED $OUT/setup_$tag.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$tag.log)" = $# ] && { LASTL=(); return 0; }
        cp $OUT/setup_$tag.log $OUT/setup_$tag.try$try.log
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
np() { PORT=$((PORT + 10)); [ $PORT -gt 32700 ] && PORT=30000; }
run() {   # <tag> <c> <s> <dir> <bin> <pass regex> <delay> <rank hosts "h0 h1 [h2]"> <args per rank...>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 pass=$6 dl=$7 r h hosts="" sp=(); local -a ord=($8); shift 8; local -a a=("$@"); local n=${#ord[@]}
    np
    for h in ${ord[@]}; do hosts+="${hosts:+,}${IP[$h]}"; done
    local L=$OUT/${tag}_${c}_$s
    for ((r = 0; r < n; r++)); do h=${ord[$r]}
        on $h "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 /run/current-system/sw/bin/perf stat -x, -e cycles,instructions,ls_any_fills_from_sys.lcl_l2,ls_any_fills_from_sys.int_cache,ls_any_fills_from_sys.ext_cache_local,ls_any_fills_from_sys.mem_io_local,ls_dmnd_fills_from_sys.mem_io_local -- $N ./$bin --rank $r --ranks $n --hosts $hosts ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); [ $r = $((n - 1)) ] || sleep $dl
    done
    wait ${sp[@]}
    local ok=1; for ((r = 0; r < n; r++)); do grep -qE "$pass" $L.r$r.log || ok=0; done
    nst ${tag}_${c}_$s ${ord[@]} || ok=0
    echo "$tag $c $s [${ord[*]}]: $(cat $L.r*.log | grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|words wrong' | sed 's/ (us per collective, 10 runs, median \[min max\])//; s/rank [0-9]: 0 of [0-9]* result words wrong //' | tr '\n' ' ') $(cat $L.r*.log | grep -hoE "$pass|FAIL[^\n]*|TIMEOUT[^\n]*" | sort | uniq -c | tr '\n' ' ')$([ $ok = 1 ] || echo ' POINT FAILED')"
    [ $ok = 1 ]
}
hosts_of() { [ $1 = 3 ] && echo "amy rose clara" || echo "amy rose"; }

fails=0
LF="--acked-step --flag-in-data --window 32"
if has loom; then
    UU="--engine ptdma --ptq $DEV --ptq-user"; UI="--engine ptdma --ptq $DEV"
    lpoint() {   # <R> <tag> <c> <s> <variant args>: clara (rank 2) submits by ioctl
        if [ $1 = 3 ]; then run $2 $3 $4 $CE ce_colln 'COLLN PASS' 4 "amy rose clara" "$UU $5" "$UU $5" "$UI $5"
        else run $2 $3 $4 $CE ce_colln 'COLLN PASS' 4 "amy rose" "$UU $5" "$UU $5"; fi
    }
    echo "== $(date -u +%T) Loom image ($LOOM_IMG), with the per-step wait"
    setup $LOOM_IMG loom $ALL || { echo "REDSHIFT FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    for R in 2; do for c in ag rs; do lpoint $R warm${R} $c 4096 "$LF" || { echo "REDSHIFT FAILED: Loom warm-up $R $c"; exit 1; }; done; done
    for R in 2; do
        echo "== $(date -u +%T) Loom, $R ranks"
        P=$PROBES3; [ $R = 2 ] && P=$PROBES2
        for rep in $(seq 1 ${REPS:-8}); do for c in $P; do for s in $SIZES; do
            lpoint $R stepfid_${R}_rep$rep $c $s "$LF" || lpoint $R stepfid_${R}_retry $c $s "$LF" || { fails=$((fails + 1)); echo "REDSHIFT WARN: Loom $R $c $s failed twice"; }
        done; done; done
    done
    ptq release; PTQ=0
fi
RX="--host --acked-step --cmd-guard 16 --flag-in-data"
warm() {   # <hosts...>: one-way bidir_rdma 16 MiB x3 on every pair, each direction (not measured)
    local hs hc d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1" prs
    [ $# = 3 ] && prs=("amy rose" "amy clara" "rose clara") || prs=("amy rose")
    for pr in "${prs[@]}"; do set -- $pr; hs=$1; hc=$2
        for d in "1 0" "0 1"; do set -- $d; np
            on $hs "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" >> $OUT/warm.log 2>&1 & local sp=$!
            sleep 4
            timeout 130 ssh -o ConnectTimeout=15 -n $hc.dos.cit.tum.de "cd $T && sudo timeout 110 $N ./bidir_rdma --client ${IP[$hs]} $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
            wait $sp
        done
    done
}
rsetup() {   # <R> <tag>: fresh setup + warm-up
    local hs; hs=$(hosts_of $1)
    setup $RDMA_IMG rdma$1_$2 $hs || return 1
    warm $hs; nst rdma_warm_$1_$2 $hs > /dev/null || echo "warm-up before $1 $2 saw a loss (block still measured)"
}
rrun() {   # <R> <c> <s> <try>
    local R=$1 c=$2 s=$3 t=$4 hs args=(); hs=$(hosts_of $R)
    for h in $hs; do args+=("$RX"); done
    run hoststepf_$R$([ $t -gt 1 ] && echo _try$t) $c $s $T rdma_colln 'RDMA COLLN PASS' 6 "$hs" "${args[@]}"
}
DESC=$(echo $SIZES | tr ' ' '\n' | sort -rn | tr '\n' ' ')
for R in 2; do
    has rdma$R || continue
    P=$PROBES3; [ $R = 2 ] && P=$PROBES2
    echo "== $(date -u +%T) RDMA registered, $R ranks, one setup per collective, sizes $DESC"
    for c in $P; do
        rsetup $R $c || { echo "REDSHIFT FAILED: RDMA setup before $R $c"; exit 1; }
        for s in $DESC; do
            rrun $R $c $s 1 && continue
            echo "== $R $c $s failed or lost packets -> fresh setup + redo"
            rsetup $R ${c}_${s}_redo || { echo "REDSHIFT FAILED: RDMA setup before $R $c $s"; exit 1; }
            rrun $R $c $s 2 || { fails=$((fails + 1)); echo "REDSHIFT WARN: RDMA $R $c $s failed again, going on"; }
        done
    done
done
echo "== $(date -u +%T) $fails points failed twice; back to the standard Loom image"; setup $U280_LOOM back $ALL || echo "REDSHIFT WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | grep -v 'Modules linked' | tail -4" | sed "s/^/kernel $h: /"; done
echo "REDSHIFT DONE $(date -Is) $OUT"
