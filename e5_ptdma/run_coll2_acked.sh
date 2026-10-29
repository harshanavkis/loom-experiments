#!/usr/bin/env bash
# Follow-up to run_coll2_ptdma.sh (2026-10-19, owner: "in the rdma pull case we need acks"): the same two-rank
# collectives with every step waiting for the sender's own completions (--acked: RDMA = every WRITE ACKed by the peer,
# Loom PTDMA = the engine finished the push), plus checks of the N-rank tools at N = 2 and the PTDMA submit cost.
# PARTS (default "bench colln loomack rdmaack rdmav80ack"):
#   bench      ptq_bench on amy (submit-only time = the ioctl's share)
#   colln      ce_colln --ranks 2 (ptdma): --verify points + ag 4 KiB timed (compare with ce_coll)
#   loom       ce_coll --engine ptdma (no ack) again, with ptdma_q reading the head register only when the ring looks full
#              (2026-10-19 13:30; the first run read it twice per step) - tag loom2
#   loomack    ce_coll --engine ptdma --acked, every collective and size
#   rdmaack    rdma_coll --host --acked, every collective and size; rdma_colln --ranks 2 --host checks
#   rdmav80ack rdma_coll (V80 ranks, read-ahead WINDOW) --acked, every collective and size (Fig 11's RDMA with acks)
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
PARTS=${PARTS:-bench colln rdmaack}   # 13:35: Loom parts wait for the user-mode PTDMA queue; rdmav80ack later
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
HOSTS=131.159.102.20,131.159.102.21
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_acked; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
hog_claim 240 amy rose || { echo "E5ACK FAILED: hosthog"; exit 1; }
setup() {
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        ! grep -q FAILED $OUT/setup_$2.log && grep -q '^SETUP OK' $OUT/setup_$2.log && break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && grep -q '^SETUP OK' $OUT/setup_$2.log
}
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
md5sum $CE/ce_coll $CE/ce_colln $T/rdma_coll $T/rdma_colln $PQ/ptdma_q.ko.k7.2.6 $PQ/ptq_bench $U280_LOOM $U280_RDMA | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=24000
pair() {   # <tag> <c> <s> <bin dir> <bin> <args0> <args1> <pass regex> [delay]
    local tag=$1 c=$2 s=$3 dir=$4 bin=$5 a0=$6 a1=$7 pass=$8 dl=${9:-4}; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "cd $dir && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep $dl
    on rose "cd $dir && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '(server|client|rank [0-9]) [a-z_0-9]+ [0-9]+ B|verify:' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log
}
if has bench || has colln || has loom || has loomack; then
    echo "== $(date -u +%T) Loom image"; setup $U280_LOOM loom || { echo "E5ACK FAILED: Loom setup"; exit 1; }
    ptq claim
fi
if has bench; then
    echo "== $(date -u +%T) ptq_bench amy"
    on amy "timeout 600 $PQ/ptq_bench --dev $DEV --sizes 64,1024,4096,16384,65536 --iters 2000" > $OUT/ptq_bench_amy.log 2>&1
    grep -E "^size|order|PTQ" $OUT/ptq_bench_amy.log
    grep -q "PTQ PASS" $OUT/ptq_bench_amy.log || { echo "E5ACK FAILED: ptq_bench (module?)"; ptq release; PARTS=$(echo " $PARTS " | sed 's/ colln \| loom \| loomack / /g'); }
fi
if has colln; then
    echo "== $(date -u +%T) ce_colln at N = 2 (ptdma)"
    for cs in "ag 65536" "a2a 4096" "rs 4096" "ar_ring 65536" "ar_direct 1048576" "bc 1048576"; do
        pair colln_verify $cs $CE ce_colln "--rank 0 --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV --verify --runs 3" \
             "--rank 1 --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV --verify --runs 3" 'COLLN PASS'
    done
    for cs in "ag 4096" "ar_ring 65536" "rs 1048576"; do
        pair colln $cs $CE ce_colln "--rank 0 --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV" \
             "--rank 1 --ranks 2 --hosts $HOSTS --engine ptdma --ptq $DEV" 'COLLN PASS'
    done
fi
if has loom; then
    echo "== $(date -u +%T) Loom (push), PTDMA ranks, no ack (cached head)"
    for c in $COLLS; do for s in $SIZES; do
        pair loom2 $c $s $CE ce_coll "--server --engine ptdma --ptq $DEV" "--client 131.159.102.20 --engine ptdma --ptq $DEV" 'COLL PASS' \
          || pair loom2_retry $c $s $CE ce_coll "--server --engine ptdma --ptq $DEV" "--client 131.159.102.20 --engine ptdma --ptq $DEV" 'COLL PASS'
    done; done
fi
if has loomack; then
    echo "== $(date -u +%T) Loom (push), PTDMA ranks, --acked"
    for c in $COLLS; do for s in $SIZES; do
        pair loomack $c $s $CE ce_coll "--server --engine ptdma --ptq $DEV --acked" "--client 131.159.102.20 --engine ptdma --ptq $DEV --acked" 'COLL PASS' \
          || pair loomack_retry $c $s $CE ce_coll "--server --engine ptdma --ptq $DEV --acked" "--client 131.159.102.20 --engine ptdma --ptq $DEV --acked" 'COLL PASS'
    done; done
fi
if has bench || has colln || has loom || has loomack; then ptq release; fi
rdma_points() {   # <tag> <extra args>
    local tag=$1 extra=$2 c s att
    for c in $COLLS; do for s in $SIZES; do
        for att in 1 2 3; do
            pair $tag$([ $att -gt 1 ] && echo _try$att) $c $s $T rdma_coll "--server --runs 6 $extra" "--client 131.159.102.20 --runs 6 $extra" 'RDMA COLL PASS' 20 && break
            setup $U280_RDMA rdma_after_${tag}_${c}_${s}_$att || { echo "E5ACK FAILED: RDMA re-setup"; return 1; }
        done
    done; done
}
if has rdmaack || has rdmav80ack; then
    echo "== $(date -u +%T) RDMA image"; setup $U280_RDMA rdma || { echo "E5ACK FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
fi
if has rdmaack; then
    echo "== $(date -u +%T) RDMA (pull), host ranks, --acked"
    rdma_points rdmaack "--host --acked" || { setup $U280_LOOM back; exit 1; }
    for cs in "ag 65536" "ar_ring 65536" "rs 4096" "bc 1048576"; do
        pair rdmacolln $cs $T rdma_colln "--rank 0 --ranks 2 --hosts $HOSTS --host" "--rank 1 --ranks 2 --hosts $HOSTS --host" 'RDMA COLLN PASS' 6
    done
fi
if has rdmav80ack; then
    echo "== $(date -u +%T) RDMA (pull), V80 ranks (read-ahead WINDOW), --acked"
    rdma_points rdmav80ack "--read-ahead 6 --acked" || { setup $U280_LOOM back; exit 1; }
    for cs in "ag 65536" "ar_ring 65536"; do
        pair rdmacolln_v80 $cs $T rdma_colln "--rank 0 --ranks 2 --hosts $HOSTS --read-ahead 6" "--rank 1 --ranks 2 --hosts $HOSTS --read-ahead 6" 'RDMA COLLN PASS' 20
    done
fi
if has rdmaack || has rdmav80ack; then echo "== $(date -u +%T) back to the Loom image"; setup $U280_LOOM back; fi
for h in amy rose; do on $h "sudo journalctl -k --since '-4h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "E5ACK DONE $(date -Is) $OUT"
