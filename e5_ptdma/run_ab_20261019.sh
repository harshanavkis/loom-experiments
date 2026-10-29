#!/usr/bin/env bash
# A/B in one session (2026-10-19 16:55): is ar_direct >= 1 MiB slower in PTDMA user mode, or was the 16:41 session slower?
# And ce_coll vs ce_colln at rs 1 MiB (the N-rank tool measured +8%). Alternating, 3 rounds; cards already on the Loom image.
#   bash ~/loom-experiments/e5_ptdma/run_ab_20261019.sh   (on clara, in tmux) -> e5_ptdma/<time>_ab/
set -u
C=/scratch/harshanavkis/loom-proj/Coyote
source $C/scripts/fpga/hosthog_loom.sh
CE=$C/examples/loom_ce/sw/build
PQ=/home/harshanavkis/loom-experiments/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
HOSTS=131.159.102.20,131.159.102.21
OUT=/home/harshanavkis/loom-experiments/e5_ptdma/$(date -u +%Y%m%d_%H%M)_ab; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
hog_claim 40 amy rose || { echo "AB FAILED: hosthog"; exit 1; }
ptq() { for h in amy rose; do timeout 120 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de "$PQ/ptq_claim.sh $1 $BDF" | sed "s/^/$h: /"; done; }
ptq claim
PORT=28000
pair() {   # <tag> <c> <s> <bin> <args0> <args1> <pass>
    local tag=$1 c=$2 s=$3 bin=$4 a0=$5 a1=$6 pass=$7; PORT=$((PORT + 10)); local L=$OUT/${tag}_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./$bin $a0 --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & local sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./$bin $a1 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "$tag $c $s: $(grep -hE '(server|client|rank [0-9]) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE "$pass" $L.r0.log $L.r1.log | tr '\n' ' ')"
}
P="--engine ptdma --ptq $DEV"
for r in 1 2 3; do
    for s in 1048576 4194304; do
        pair ioctl_r$r ar_direct $s ce_coll "--server $P" "--client 131.159.102.20 $P" 'COLL PASS'
        pair user_r$r ar_direct $s ce_coll "--server $P --ptq-user" "--client 131.159.102.20 $P --ptq-user" 'COLL PASS'
    done
    pair coll_r$r rs 1048576 ce_coll "--server $P --ptq-user" "--client 131.159.102.20 $P --ptq-user" 'COLL PASS'
    pair colln_r$r rs 1048576 ce_colln "--rank 0 --ranks 2 --hosts $HOSTS $P --ptq-user" "--rank 1 --ranks 2 --hosts $HOSTS $P --ptq-user" 'COLLN PASS'
done
ptq release
echo "AB DONE $(date -Is) $OUT"
