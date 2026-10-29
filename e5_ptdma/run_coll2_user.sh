#!/usr/bin/env bash
# E5 at two ranks, Loom (push) with PTDMA ranks in USER MODE (ptdma_q: descriptors and tail written from user space, no
# syscall per push; 2026-10-19 16:20), amy = rank 0, rose = rank 1, host memory. The counterpart RDMA (pull) numbers are
# e5_ptdma/20261019_1258 (rdma_coll --host) and 20261019_1353_acked (rdma_coll --host --acked).
# PARTS (default "verify user useracked colln"):
#   verify     ce_coll --engine ptdma --ptq-user --verify points (a flag never ahead of its data in user mode)
#   user       every collective and size, no ack           -> user_<c>_<s>
#   useracked  every collective and size, --acked          -> useracked_<c>_<s>
#   colln      ce_colln --ranks 2 --ptq-user: --verify points, then ag 4 KiB / ar_ring 64 KiB / rs 1 MiB timed
#   bash ~/loom-experiments/e5_ptdma/run_coll2_user.sh      (on clara, in tmux)  -> e5_ptdma/<time>_user/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
PARTS=${PARTS:-verify user useracked colln}
COLLS=${COLLS:-ag a2a rs ar_ring ar_direct bc}; SIZES=${SIZES:-1024 4096 16384 65536 262144 1048576 4194304 16777216}
HOSTS=131.159.102.20,131.159.102.21
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_user; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
has() { [[ " $PARTS " == *" $1 "* ]]; }
hog_claim 150 amy rose || { echo "E5USER FAILED: hosthog"; exit 1; }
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
md5sum $CE/ce_coll $CE/ce_colln $PQ/ptdma_q.ko.k7.2.6 $U280_LOOM | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=27000
pair() {   # <tag> <c> <s> <bin> <args0> <args1> <pass regex>
    local tag=$1 c=$2 s=$3 bin=$4 a0=$5 a1=$6 pass=$7; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '(server|client|rank [0-9]) [a-z_0-9]+ [0-9]+ B|verify:' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass|FAIL[^\n]*" $L.r0.log $L.r1.log | tr '\n' ' ')"
    grep -qE "$pass" $L.r0.log && grep -qE "$pass" $L.r1.log
}
U="--engine ptdma --ptq $DEV --ptq-user"
echo "== $(date -u +%T) Loom image"
setup $U280_LOOM loom || { echo "E5USER FAILED: Loom setup"; exit 1; }
ptq claim
if has verify; then
    echo "== $(date -u +%T) verify, user mode"
    ok=1
    for cs in "ag 65536" "ag 1048576" "a2a 4096" "ar_ring 65536" "ar_direct 1048576" "bc 16777216" "rs 4096"; do
        pair verify $cs ce_coll "--server $U --verify --runs 3" "--client 131.159.102.20 $U --verify --runs 3" 'COLL PASS' || ok=0
    done
    [ $ok = 1 ] || { echo "E5USER FAILED: verify"; ptq release; exit 1; }
fi
for part in user useracked; do
    has $part || continue
    extra=""; [ $part = useracked ] && extra="--acked"
    echo "== $(date -u +%T) Loom (push), PTDMA user mode $extra"
    for c in $COLLS; do for s in $SIZES; do
        pair $part $c $s ce_coll "--server $U $extra" "--client 131.159.102.20 $U $extra" 'COLL PASS' \
          || pair ${part}_retry $c $s ce_coll "--server $U $extra" "--client 131.159.102.20 $U $extra" 'COLL PASS'
    done; done
done
if has colln; then
    echo "== $(date -u +%T) ce_colln at N = 2, user mode"
    for cs in "ag 65536" "a2a 4096" "rs 4096" "ar_ring 65536" "ar_direct 1048576" "bc 1048576"; do
        pair colln_verify $cs ce_colln "--rank 0 --ranks 2 --hosts $HOSTS $U --verify --runs 3" "--rank 1 --ranks 2 --hosts $HOSTS $U --verify --runs 3" 'COLLN PASS'
    done
    for cs in "ag 4096" "ar_ring 65536" "rs 1048576"; do
        pair colln $cs ce_colln "--rank 0 --ranks 2 --hosts $HOSTS $U" "--rank 1 --ranks 2 --hosts $HOSTS $U" 'COLLN PASS'
    done
fi
ptq release
for h in amy rose; do on $h "sudo journalctl -k --since '-3h' --no-pager | grep -E 'IO_PAGE_FAULT|AMD-Vi.*fault|BUG:|Oops' | tail -3" | sed "s/^/kernel $h: /"; done
echo "E5USER DONE $(date -Is) $OUT"
