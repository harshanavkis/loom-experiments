#!/usr/bin/env bash
# E5 at two ranks with the flag in the data (2026-10-25, owner OK): the 2-rank row of the collectives figure with the 3-rank
# row's protocol, binaries and images. 2-host copy of run_coll3.sh (amy = rank 0, rose = rank 1, host memory):
#   verify2f  ce_colln --ranks 2 --verify --flag-in-data, every collective at 4 KiB, 64 KiB, 1 MiB (flag never ahead of data)
#   loom      ce_colln --ranks 2 --engine ptdma --ptq-user, LVARS (default ptdmaackedfid = --acked --flag-in-data), one block
#   rdma      rdma_colln --ranks 2, RVARS (default hoststepf hoststagedstepf = --host --acked-step --cmd-guard 16
#             --flag-in-data [--stage]); every (point, variant) on its own fresh setup + one-way warm-up both directions,
#             nstats after every point; a failure or loss -> one fresh setup + redo (then WARN, go on)
# Images (default = the 3-rank row's, run_fid3_20261025.sh): loom-switch-stamp, perf_rdma-stamp-noila. NO_HOG honoured,
# V80s left alone ('none'), bench_env on both (restored on EXIT), numactl -C 32-35 -m 1, --runs 11 (1 warm-up + 10 timed).
#   tmux new-session -d -s coll2f "bash ~/loom-experiments/e5_ptdma/run_coll2fid_20261025.sh 2>&1 | tee ~/loom-experiments/e5_ptdma/run_coll2fid.log"
#   -> e5_ptdma/<time>_coll2f/   (table.py --session <dir>; same variant names as the 3-rank run)
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
B=/home/harshanavkis/coyote-bitstreams
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
HOSTS2=131.159.102.20,131.159.102.21
declare -A IP=([amy]=131.159.102.20 [rose]=131.159.102.21)
PARTS=${PARTS:-verify2f loom rdma}
LOOM_IMG=${LOOM_IMG:-$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit}
RDMA_IMG=${RDMA_IMG:-$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit}
LVARS=${LVARS:-ptdmaackedfid}
RVARS=${RVARS:-hoststepf hoststagedstepf}
COLLS=${COLLS:-ag a2a rs ar_ring bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_coll2f; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose"

if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim ${HOG_MIN:-240} amy rose || { echo "COLL2F FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { for h in $ALL; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln|rdma_coll|rdma_colln|bidir_rdma) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    [ -f /home/harshanavkis/loom-experiments/NO_HOG ] || hog_release
}
trap cleanup EXIT
trap 'echo "COLL2F FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "COLL2F FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $T/rdma_colln $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

setup() {   # <u280 image> <tag>: both SETUP OK (V80s left alone)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }
PORT=33000
duo() {   # <tag> <c> <s> <bin dir> <bin> <args amy> <args rose> <pass regex> <delay>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 dl=$9; local -a a=("$6" "$7"); local pass=$8 r h sp=(); PORT=$((PORT + 10))
    local L=$OUT/${tag}_${c}_$s; r=0
    for h in $ALL; do
        on $h "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin --rank $r --ranks 2 --hosts $HOSTS2 ${a[$r]} --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); r=$((r + 1)); [ $h = rose ] || sleep $dl
    done
    wait ${sp[@]}
    echo "$tag $c $s: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|verify:' $L.r0.log $L.r1.log | sed 's/(us per collective, //; s/pieces seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log
}
UU="--engine ptdma --ptq $DEV --ptq-user"
declare -A LX=([ptdma]="" [ptdmaacked]="--acked" [ptdmaackedfid]="--acked --flag-in-data")

if has verify2f || has loom; then
    echo "== $(date -u +%T) Loom image on amy, rose"
    setup $LOOM_IMG loom || { echo "COLL2F FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
fi
if has verify2f; then   # the flag (last word) must not arrive before the data (first word)
    echo "== $(date -u +%T) ce_colln --ranks 2 --verify --flag-in-data"
    ok=1
    for c in $COLLS; do for s in 4096 65536 1048576; do
        duo verify2f $c $s $CE ce_colln "$UU --verify --flag-in-data" "$UU --verify --flag-in-data" 'COLLN PASS' 4 || ok=0
    done; done
    [ $ok = 1 ] || { echo "COLL2F FAILED: verify2f"; exit 1; }
fi
if has loom; then
    echo "== $(date -u +%T) Loom (push), 2 ranks"
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n $LVARS); do
            duo $v $c $s $CE ce_colln "$UU ${LX[$v]}" "$UU ${LX[$v]}" 'COLLN PASS' 4 \
              || duo ${v}_retry $c $s $CE ce_colln "$UU ${LX[$v]}" "$UU ${LX[$v]}" 'COLLN PASS' 4
        done
        n=$((n + 1))
    done; done
fi
if [ $PTQ = 1 ]; then ptq release; PTQ=0; fi
declare -A RX=([hostacked]="--host --acked" [hoststaged]="--host --acked --stage"
          [hoststepf]="--host --acked-step --cmd-guard 16 --flag-in-data" [hoststagedstepf]="--host --acked-step --stage --cmd-guard 16 --flag-in-data")
nst2() {   # <tag>: nstats of both; returns 1 on any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" >> $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || { bad=1; echo "LOSS at $1 on $h: $out"; }
    done
    return $bad
}
warm2() {   # one-way bidir_rdma 16 MiB x3 amy <-> rose, each direction (not measured)
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 10))
        on amy "cd $T && sudo timeout 120 $N ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
        sleep 4
        timeout 130 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cd $T && sudo timeout 110 $N ./bidir_rdma --client ${IP[amy]} $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
}
rpt() {   # <variant> <c> <s> <try>: fresh setup + warm-up, the point, nstats; 2 = setup failed
    setup $RDMA_IMG rdma_${1}_${2}_${3}_$4 || return 2
    warm2; nst2 rdma_warm_${1}_${2}_${3}_$4 > /dev/null || echo "warm-up before $1 $2 $3 saw a loss (point still measured)"
    duo $1$([ $4 -gt 1 ] && echo _try$4) $2 $3 $T rdma_colln "${RX[$1]}" "${RX[$1]}" 'RDMA COLLN PASS' 6; local rc=$?
    nst2 rdma_${1}_${2}_${3}_$4 || rc=1
    return $rc
}
if has rdma; then
    echo "== $(date -u +%T) RDMA, 2 ranks, a fresh setup per point and variant"
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n $RVARS); do
            rpt $v $c $s 1; rc=$?
            [ $rc = 2 ] && { echo "COLL2F FAILED: RDMA setup before $v $c $s"; exit 1; }
            if [ $rc != 0 ]; then
                echo "== $v $c $s failed or lost packets -> one fresh setup + redo"
                rpt $v $c $s 2; rc=$?
                [ $rc = 2 ] && { echo "COLL2F FAILED: RDMA setup before $v $c $s"; exit 1; }
                [ $rc = 0 ] || echo "COLL2F WARN: RDMA $v $c $s failed again, going on"
            fi
        done
        n=$((n + 1))
    done; done
    echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "COLL2F WARN: setup back failed"
fi
for h in $ALL; do on $h "sudo journalctl -k --since '-4h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q' | tail -4" | sed "s/^/kernel $h: /"; done
echo "COLL2F DONE $(date -Is) $OUT"
