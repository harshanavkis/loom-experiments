#!/usr/bin/env bash
# E5 at four ranks, two per host (2026-10-22, QP sharing): amy = ranks 0 and 1, rose = ranks 2 and 3, data in host memory.
# Ranks on one host exchange data by CPU copies into each other's region (a shared hugetlbfs file); remote peers as at
# 2 and 3 ranks. Loom (push) = ce_colln --engine ptdma --ptq-user, two QP modes:
#   pp     one QP per pair of ranks on different hosts (4 QPs per card)
#   sh     --share-qp: one QP per pair of hosts, owned by each host's first rank; the second rank's windows use it
# RDMA (pull) = rdma_colln --host --acked (one QP per pair of ranks on different hosts; RDMA cannot share a QP).
# Each rank of a host has its own PTDMA engine (slot 0: e8:00.2, slot 1: e9:00.2) and its own node-1 cores (32-35, 36-39).
# Controlled environment as run_coll3.sh: hosthog amy/rose, bench_env.sh on (restored on EXIT with ptq release and hosthog
# release), `bench_env.sh show` first in every log.
# PARTS (default "loom rdma"): a FUNCTIONAL test (not for the paper's numbers):
#   loom   Loom image; --verify: every collective at 4 KiB, 64 KiB, 1 MiB in pp and sh (+ bc (a) and (b) at 4 KiB); then the
#          result check (no --verify) at 8 MiB (the largest size whose windows fit the 128 MiB uwin at two ranks a card)
#   rdma   RDMA image, one-way warm-up (bidir_rdma), every collective at 4 KiB and 64 KiB, result check
# nstats after each block. The U280s end on the standard Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_coll4.sh      (on clara, in tmux)  -> e5_ptdma/<time>_coll4/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDFS="0000:e8:00.2 0000:e9:00.2"
DEV=(/dev/ptq_0000_e8_00_2 /dev/ptq_0000_e9_00_2)
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
CORES=(32-35 36-39)
RUNS=${RUNS:-3}
HOSTS4=131.159.102.20,131.159.102.20,131.159.102.21,131.159.102.21
RH=(amy amy rose rose); SLOT=(0 1 0 1)
PARTS=${PARTS:-loom rdma}
LOOM_IMG=${LOOM_IMG:-$U280_LOOM}; RDMA_IMG=${RDMA_IMG:-$U280_RDMA}   # the images under test (default: the standard ones)
RT=${RT:-$T}; RARGS=${RARGS:---host --acked}   # PROCPAIR=1: one RDMA process per host (both ranks as threads)
#   # 2026-10-24: RDMA binary dir / args (e.g. RT=.../build_lock RARGS="--host --acked --post-lock")
RSIZES=${RSIZES:-4096 65536}   # RDMA sizes (larger only on an image with the rdma_flow per-QP window fix)
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_coll4; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
ALL="amy rose"

# 2026-10-24 (owner: someone else needs the hosts): no hosthog while ~/loom-experiments/NO_HOG exists; LOOM_HOG set
# so that setup_loom_hosts.sh does not claim either
if [ -f /home/harshanavkis/loom-experiments/NO_HOG ]; then export LOOM_HOG="off (NO_HOG)"; echo "hosthog: OFF (NO_HOG)"
else hog_claim 120 amy rose || { echo "COLL4 FAILED: hosthog"; exit 1; }; fi
PTQ=0
ptq() { local h b; for h in $ALL; do for b in $BDFS; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $b" | sed "s/^/$h: /"; done; done; }
cleanup() {
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_colln|rdma_colln|bidir_rdma) '; sudo sh -c 'rm -f /dev/hugepages/loomcolln_* /dev/hugepages/loomrcolln_* /dev/shm/loomrcolln_lock_*'" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "COLL4 FAILED: interrupted"; exit 1' INT TERM
for h in $ALL; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in $ALL; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "COLL4 FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_colln $RT/rdma_colln $T/bidir_rdma $PQ/ptdma_q.ko.k7.2.6 $LOOM_IMG $RDMA_IMG $BENV | tee $OUT/binaries.md5
for h in $ALL; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/ || { echo "COLL4 FAILED: rsync to $h"; exit 1; }; done   # /scratch is per host

setup() {   # <u280 image> <tag>: both SETUP OK (V80s not used: '-')
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 none $ALL > $OUT/setup_$2.log 2>&1   # V80s never touched (owner 2026-10-22)
        grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
        ! grep -q FAILED $OUT/setup_$2.log && [ "$(grep -c '^SETUP OK' $OUT/setup_$2.log)" = 2 ] && return 0
        cp $OUT/setup_$2.log $OUT/setup_$2.try$try.log
    done
    return 1
}
nst() {   # <tag>: nstats both hosts; returns 1 if any Retrans or PSN drop
    local h out bad=0
    for h in $ALL; do
        out=$(timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats" | sed 's/\x1b\[[0-9;]*m//g' | grep -E '^(ROCE (RX|TX)|PSN|Retrans|STRM)' | tr '\n' ' ')
        echo "nstats $1 $h: $out" | tee -a $OUT/nstats.log
        echo "$out" | grep -qE 'PSN drop cnt: 0 Retrans cnt: 0 ' || bad=1
    done
    return $bad
}
PORT=33000
quad() {   # <tag> <c> <s> <bin dir> <bin> <args (ptq and cores are added per slot)> <pass regex> <ptq: 1|0>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 args=$6 pass=$7 usq=$8 r sp=() x; PORT=$((PORT + 20))
    local L=$OUT/${tag}_${c}_$s
    if [ "${PROCPAIR:-0}" = 1 ] && [ $usq = 0 ]; then
        # 2026-10-24 (owner: "do the balboa thing"): ONE process per host runs both of its ranks (threads, one pid), as
        # CREED's multi-QP evaluation; pinned to both ranks' cores. Logs <point>.p0.log (amy: ranks 0,1), .p1.log (rose: 2,3)
        local hh
        for hh in 0 1; do
            on ${RH[$((2 * hh))]} "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $NUMA -C 32-39 -m 1 ./$bin --rank $((2 * hh)),$((2 * hh + 1)) --ranks 4 --hosts $HOSTS4 $args --coll $c --size $s --runs $RUNS --port $PORT" > $L.p$hh.log 2>&1 &
            sp+=($!); sleep 2
        done
        wait ${sp[@]}
        echo "$tag $c $s: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|result words wrong' $L.p?.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.p?.log | tr '\n' ' ')"
        for hh in 0 1; do [ "$(grep -cE "$pass" $L.p$hh.log)" = 2 ] || return 1; done
        return 0
    fi
    for r in 0 1 2 3; do
        x=""; [ $usq = 1 ] && x="--ptq ${DEV[${SLOT[$r]}]}"
        on ${RH[$r]} "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $NUMA -C ${CORES[${SLOT[$r]}]} -m 1 ./$bin --rank $r --ranks 4 --hosts $HOSTS4 $args $x --coll $c --size $s --runs $RUNS --port $PORT" > $L.r$r.log 2>&1 &
        sp+=($!); sleep 2
    done
    wait ${sp[@]}
    echo "$tag $c $s: $(grep -hE '^rank [0-9] [a-z_0-9]+ [0-9]+ B|verify:|result words wrong' $L.r?.log | sed 's/(us per collective, //; s/pieces seen before their data (flag ahead of data)/ahead/' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r?.log | tr '\n' ' ')"
    for r in 0 1 2 3; do grep -qE "$pass" $L.r$r.log || return 1; done
}
UU="--engine ptdma --ptq-user"
declare -A QM=([pp]="" [sh]="--share-qp")
fails=0

if has loom; then
    echo "== $(date -u +%T) Loom image on amy, rose"
    setup $LOOM_IMG loom || { echo "COLL4 FAILED: Loom setup"; exit 1; }
    ptq claim; PTQ=1
    # the first launch after a setup can spend ~10 s in first-touch page faults (rose): one warm-up point, not counted
    quad warmup ag 4096 $CE ce_colln "$UU" 'COLLN PASS' 1 || echo "(warm-up point failed, not counted)"
    for m in pp sh; do
        echo "== $(date -u +%T) Loom, 4 ranks, $m, --verify"
        for c in $COLLS; do for s in 4096 65536 1048576; do
            quad verify_$m $c $s $CE ce_colln "$UU ${QM[$m]} --verify" 'COLLN PASS' 1 || fails=$((fails + 1))
        done; done
        for x in ack-store stamp; do
            quad verify_${m}_$x bc 4096 $CE ce_colln "$UU ${QM[$m]} --$x --verify" 'COLLN PASS' 1 || fails=$((fails + 1))
        done
        echo "== $(date -u +%T) Loom, 4 ranks, $m, result check at 8 MiB"
        for c in $COLLS; do
            quad check_$m $c 8388608 $CE ce_colln "$UU ${QM[$m]}" 'COLLN PASS' 1 || fails=$((fails + 1))
        done
    done
    nst loom_block || echo "Loom block: counters show a loss (see nstats.log)"
    ptq release; PTQ=0
fi
warm() {   # one-way bidir_rdma 16 MiB x3, each direction (not measured)
    local d a="--size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --wait 1 --ack 1"
    for d in "1 0" "0 1"; do set -- $d; PORT=$((PORT + 20))
        timeout 150 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "cd $T && sudo timeout 120 $NUMA -C 32-35 -m 1 ./bidir_rdma --server $a --send $1 --peer-sends $2 --port $PORT" > $OUT/warm.log 2>&1 & local sp=$!
        sleep 4
        timeout 140 ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "cd $T && sudo timeout 110 $NUMA -C 32-35 -m 1 ./bidir_rdma --client 131.159.102.20 $a --send $2 --peer-sends $1 --port $PORT" >> $OUT/warm.log 2>&1
        wait $sp
    done
}
if has rdma; then
    echo "== $(date -u +%T) RDMA image on amy, rose"
    setup $RDMA_IMG rdma || { echo "COLL4 FAILED: RDMA setup"; exit 1; }
    warm
    nst rdma_warm || echo "RDMA warm-up saw a loss"
    quad rdma_warmup ag 4096 $RT rdma_colln "$RARGS" 'RDMA COLLN PASS' 0 || echo "(warm-up point failed, not counted)"
    for c in $COLLS; do for s in $RSIZES; do
        quad rdma $c $s $RT rdma_colln "$RARGS" 'RDMA COLLN PASS' 0 && continue
        # a failed point leaves Coyote's RoCE wedged (testbed pitfall 3): counters, one fresh setup + warm-up, one redo
        nst rdma_fail_${c}_$s
        setup $RDMA_IMG rdma_redo_${c}_$s || { echo "COLL4 FAILED: RDMA re-setup"; exit 1; }
        warm; nst rdma_redo_warm_${c}_$s || echo "RDMA warm-up saw a loss"
        quad rdma_redo $c $s $RT rdma_colln "$RARGS" 'RDMA COLLN PASS' 0 && continue
        fails=$((fails + 1))   # a failed redo leaves the cards wedged too: fresh setup + warm-up before the next point
        setup $RDMA_IMG rdma_after_redo_${c}_$s || { echo "COLL4 FAILED: RDMA re-setup"; exit 1; }
        warm; nst rdma_after_redo_warm_${c}_$s || echo "RDMA warm-up saw a loss"
    done; done
    nst rdma_block || echo "RDMA block: counters show a loss (see nstats.log)"
fi
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back || echo "COLL4 WARN: setup back failed"
for h in $ALL; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops|ptdma_q|WARNING' | tail -4" | sed "s/^/kernel $h: /"; done
echo "COLL4 DONE $(date -Is) $OUT, $fails failed point(s)"
