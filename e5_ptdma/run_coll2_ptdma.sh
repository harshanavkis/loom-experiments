#!/usr/bin/env bash
# E5 at two ranks with HOST-memory ranks on amy (rank 0) and rose (rank 1), 2026-10-19:
#   Loom (push): ce_coll --engine ptdma: a PTDMA engine (ptdma_q, node-1 function e8:00.2) pushes each step into the
#                U280 window, the CPU waits for the peer's flag and reduces
#   RDMA (pull): rdma_coll --host: the CPU posts each step's WRITE (+ flag WRITE), the U280 reads the payload from host
#                memory, the CPU waits and reduces
# PARTS (default "smoke loom rdma"): smoke = Loom --verify runs (flag never ahead of its data); then the timed runs.
#   bash ~/loom-experiments/e5_ptdma/run_coll2_ptdma.sh      (on clara, in tmux)  -> e5_ptdma/<time>/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
PARTS=${PARTS:-smoke loom rdma}
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M); mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 180 amy rose || { echo "E5PT FAILED: hosthog"; exit 1; }
setup() {   # <image> <tag>: positive success only (both hosts)
    local try
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        [ $(grep -c '^SETUP OK' $OUT/setup_$2.log) -ge 1 ] && ! grep -q FAILED $OUT/setup_$2.log && break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log | sed "s/^/setup $2: /"
    ! grep -q FAILED $OUT/setup_$2.log && grep -q '^SETUP OK' $OUT/setup_$2.log
}
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
md5sum $CE/ce_coll $T/rdma_coll $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM $U280_RDMA | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=21000
loom_point() {   # <coll> <size> <tag> [extra args]
    local c=$1 s=$2 tag=$3; shift 3; PORT=$((PORT + 2)); local L=$OUT/${tag}_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_coll --server --coll $c --size $s --port $PORT --engine ptdma --ptq $DEV $*" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_coll --client 131.159.102.20 --coll $c --size $s --port $PORT --engine ptdma --ptq $DEV $*" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B|verify:' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -q 'COLL PASS' $L.r0.log && grep -q 'COLL PASS' $L.r1.log
}
if [[ " $PARTS " == *" smoke "* || " $PARTS " == *" loom "* ]]; then
    echo "== $(date -u +%T) Loom image"
    setup $U280_LOOM loom || { echo "E5PT FAILED: Loom setup"; exit 1; }
    ptq claim
fi
if [[ " $PARTS " == *" smoke "* ]]; then
    echo "== $(date -u +%T) smoke (--verify)"
    ok=1
    for cs in "ag 65536" "ag 1048576" "a2a 4096" "ar_ring 65536" "ar_direct 1048576" "bc 16777216" "rs 4096"; do
        loom_point $cs verify --verify --runs 3 || ok=0
    done
    [ $ok = 1 ] || { echo "E5PT FAILED: smoke"; ptq release; exit 1; }
fi
if [[ " $PARTS " == *" loom "* ]]; then
    echo "== $(date -u +%T) Loom (push), PTDMA ranks"
    for c in $COLLS; do for s in $SIZES; do
        loom_point $c $s loom || { echo "retry"; loom_point $c $s loom_retry; }
    done; done
fi
if [[ " $PARTS " == *" smoke "* || " $PARTS " == *" loom "* ]]; then ptq release; fi
if [[ " $PARTS " == *" rdma "* ]]; then
    echo "== $(date -u +%T) RDMA image"
    setup $U280_RDMA rdma || { echo "E5PT FAILED: RDMA setup"; setup $U280_LOOM back; exit 1; }
    for c in $COLLS; do for s in $SIZES; do
        for att in 1 2 3; do
            PORT=$((PORT + 2)); L=$OUT/rdma_${c}_$s; [ $att -gt 1 ] && L=$L.try$att
            on amy "cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_coll --server --coll $c --size $s --runs 6 --host --port $PORT" > $L.r0.log 2>&1 & sp=$!
            sleep 20
            on rose "cd $T && sudo stdbuf -oL timeout 270 $N ./rdma_coll --client 131.159.102.20 --coll $c --size $s --runs 6 --host --port $PORT" > $L.r1.log 2>&1
            wait $sp
            echo "rdma $c $s (try $att): $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'RDMA COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
            grep -q 'RDMA COLL PASS' $L.r0.log && grep -q 'RDMA COLL PASS' $L.r1.log && break
            setup $U280_RDMA rdma_after_${c}_${s}_$att || { echo "E5PT FAILED: RDMA re-setup"; break 3; }
        done
    done; done
    echo "== $(date -u +%T) back to the Loom image"
    setup $U280_LOOM back
fi
for h in amy rose; do on $h "sudo dmesg | grep -iE 'ptdma_q|IO_PAGE_FAULT|AMD-Vi|BUG|Oops' | tail -5" | sed "s/^/dmesg $h: /"; done
echo "E5PT DONE $(date -Is) $OUT"
