#!/usr/bin/env bash
# E5 at two ranks, ONE session in a controlled environment (2026-10-19, owner: the stable environment is part of the script,
# set up before anything is measured). amy = rank 0, rose = rank 1.
#   1. hosthog claim amy rose; bench_env.sh on (both); restored on EXIT (bench_env.sh off, ptq release, hosthog release),
#      also on failure or Ctrl-C
#   2. setup Loom U280 image + V80 image; both V80s must be at x16 (one more setup if not)
#   3. Loom block: per point (collective, size) the variants run interleaved, the order rotated point by point:
#        user        ce_coll --engine ptdma --ptq-user                (PTDMA user mode)
#        useracked   ce_coll --engine ptdma --ptq-user --acked
#        v80         ce_coll (V80 engine)
#        bc only:    ackst, ackst_acked (bc (a): ack = CPU store), stamp, stamp_acked (bc (b): stamped last word, no flag)
#   4. RDMA image (setup, x16 check), RDMA block, same interleaving:
#        host, hostacked (rdma_coll --host [--acked]), ra6, ra6acked (rdma_coll --read-ahead 6 [--acked], V80 ranks)
#      a failed RDMA point: fresh RDMA setup, up to 3 tries (a lost write wedges the RoCE stack)
#   5. setup back to the standard Loom image
# Every process pinned: numactl -C 32-35 -m 1 (node 1 on both hosts). Every point's r0/r1 log starts with that host's
# `bench_env.sh show`. --runs 11 = 1 warm-up + 10 timed; every run's time is in the log (table.py: median + 95% CI).
#   PARTS (default "loom rdma"), COLLS, SIZES override the lists
#   bash ~/loom-experiments/e5_ptdma/run_coll2_session.sh      (on clara, in tmux)  -> e5_ptdma/<time>_session/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
BENV=/home/harshanavkis/loom-experiments/bench_env.sh
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -C 32-35 -m 1"
RUNS=11
PARTS=${PARTS:-loom rdma}
ALL="amy rose"
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_session; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }

# ---- 1. exclusive hosts, stable environment, restored on any exit ----
hog_claim 240 amy rose || { echo "SESSION FAILED: hosthog"; exit 1; }
PTQ=0
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
cleanup() {
    # ranks still running on the hosts (an interrupted pair/trio: only the local ssh dies) hold the card and block setups
    for h in $ALL; do timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "sudo pkill -KILL -f '^./(ce_coll|ce_colln|rdma_coll|rdma_colln) '" ; done
    [ $PTQ = 1 ] && { ptq release; PTQ=0; }
    for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV off" | sed 's/^/bench_env off: /'; done
    hog_release
}
trap cleanup EXIT
trap 'echo "SESSION FAILED: interrupted"; exit 1' INT TERM
for h in amy rose; do timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV on" | tee -a $OUT/bench_env.log; done
for h in amy rose; do
    timeout 30 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$BENV show" | grep -q "governor [0-9]*xperformance boost 0 smt \(off\|notsupported\) numa_balancing 0 dma_latency held0" \
        || { echo "SESSION FAILED: bench_env on $h"; exit 1; }
done
md5sum $CE/ce_coll $T/rdma_coll $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA $V80_LOOM $BENV | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done

# ---- setup: both hosts SETUP OK and both V80s at x16 ----
setup() {   # <u280 image> <v80 image or -> <tag>
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $2 amy rose > $OUT/setup_$3.log 2>&1
        grep -E '^SETUP|FAILED' $OUT/setup_$3.log | sed "s/^/setup $3: /"
        ! grep -q FAILED $OUT/setup_$3.log && [ "$(grep -c '^SETUP OK.*V80 16.0 GT/s PCIe x16' $OUT/setup_$3.log)" = 2 ] && return 0
        cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log
    done
    return 1
}

# ---- one point of one variant: both ranks, env line first in each log ----
PORT=29000
pair() {   # <tag> <c> <s> <bin dir> <bin> <args0> <args1> <pass regex> <client delay>
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 a0=$6 a1=$7 pass=$8 dl=$9; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "$BENV show; cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --runs $RUNS --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $dl
    on rose "$BENV show; cd $dir && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --runs $RUNS --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log
}
rot() { local n=$1; shift; local a=("$@"); local i; for ((i = 0; i < ${#a[@]}; i++)); do echo ${a[$(( (i + n) % ${#a[@]} ))]}; done; }

# ---- 3. Loom block ----
U="--engine ptdma --ptq $DEV --ptq-user"
declare -A LARGS=([user]="$U" [useracked]="$U --acked" [v80]="" [ackst]="$U --ack-store" [ackst_acked]="$U --ack-store --acked"
                  [stamp]="$U --stamp" [stamp_acked]="$U --stamp --acked")
if has loom; then
    echo "== $(date -u +%T) Loom image + V80 image"
    setup $U280_LOOM $V80_LOOM loom || { echo "SESSION FAILED: Loom setup (or a V80 not at x16)"; exit 1; }
    ptq claim; PTQ=1
    n=0
    for c in $COLLS; do for s in $SIZES; do
        vs="user useracked v80"; [ $c = bc ] && vs="$vs ackst ackst_acked stamp stamp_acked"
        for v in $(rot $n $vs); do
            pair $v $c $s $CE ce_coll "--server ${LARGS[$v]}" "--client 131.159.102.20 ${LARGS[$v]}" 'COLL PASS' 4 \
              || pair ${v}_retry $c $s $CE ce_coll "--server ${LARGS[$v]}" "--client 131.159.102.20 ${LARGS[$v]}" 'COLL PASS' 4
        done
        n=$((n + 1))
    done; done
    ptq release; PTQ=0
fi

# ---- 4. RDMA block ----
declare -A RARGS=([host]="--host" [hostacked]="--host --acked" [ra6]="--read-ahead 6" [ra6acked]="--read-ahead 6 --acked")
if has rdma; then
    echo "== $(date -u +%T) RDMA image"
    setup $U280_RDMA - rdma || { echo "SESSION FAILED: RDMA setup (or a V80 not at x16)"; exit 1; }
    n=0
    for c in $COLLS; do for s in $SIZES; do
        for v in $(rot $n host hostacked ra6 ra6acked); do
            for att in 1 2 3; do
                pair $v$([ $att -gt 1 ] && echo _try$att) $c $s $T rdma_coll "--server ${RARGS[$v]}" "--client 131.159.102.20 ${RARGS[$v]}" 'RDMA COLL PASS' 20 && break
                setup $U280_RDMA - rdma_after_${v}_${c}_${s}_$att || { echo "SESSION FAILED: RDMA re-setup"; exit 1; }
            done
        done
        n=$((n + 1))
    done; done
fi

# ---- 5. back to the standard Loom image ----
echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM - back || echo "SESSION WARN: setup back failed"
for h in amy rose; do on $h "sudo journalctl -k --since '-4h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "SESSION DONE $(date -Is) $OUT"
