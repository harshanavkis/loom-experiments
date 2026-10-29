#!/usr/bin/env bash
# 2026-10-19 step 1 test: ce_remote --prog with --ack (receiver writes the ack back, sender polls it), Loom image.
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019
OUT=$R/$(date -u +%Y%m%d_%H%M)_test_ack_loom; mkdir -p $OUT; echo "out $OUT"
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 amy rose || exit 1
CE=$C/examples/loom_ce/sw/build
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/ || { echo "rsync $h failed"; exit 1; }; done
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
PORT=19700
for dst in host v80; do for size in 4096 67108864; do
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024; PORT=$((PORT + 2)); L=$OUT/loom_${dst}_$size
    lv=""; [ $dst = v80 ] && lv="--land-v80 --no-stamp --trace 2"
    on amy "cd $CE && sudo stdbuf -oL timeout 120 $NUMA ./ce_remote --server $lv --size $size --port $PORT --ack" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 100 $NUMA ./ce_remote --client 131.159.102.20 --reps 3 --burst $burst --prog --port $PORT --ack" > $L.client.log 2>&1
    wait $sp
    echo "== loom -> $dst $size x $burst"
    grep -hE "^(ok|FAIL)|ack back|trace:|PASS|FAIL" $L.server.log $L.client.log | cut -c1-260
done; done
echo "TEST_ACK_LOOM: done $(date -Is)"
