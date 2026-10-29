#!/usr/bin/env bash
# 2026-10-19: Loom E1 V80 landing at 64 MiB had no stall-free run in 10 (best 11.89; 10-16 12.22) -> 20 more runs at 16/64 MiB
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; CE=$C/examples/loom_ce/sw/build
OUT=$(ls -td $R/*_loom_session | head -1)
pick() { local s; for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || exit 1; source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 amy rose || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"; PORT=26100
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for size in 67108864 16777216; do burst=$((67108864 / size)); PORT=$((PORT + 2)); L=$OUT/e1_loom_v80_${size}_r20
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --server --land-v80 --no-stamp --trace 2 --size $size --port $PORT --ack" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 280 $N ./ce_remote --client 131.159.102.20 --reps 20 --burst $burst --prog --port $PORT --ack" > $L.client.log 2>&1
    wait $sp
    echo "e1 loom -> v80 $size x $burst (20 runs): landed $(sed -nE 's/^ +trace: .*V80 W beats \+[0-9]+, first [0-9.]+ us, last [0-9.]+ us \(([0-9.]+) GB\/s\).*/\1/p' $L.server.log | tr '\n' ' ')| acked $(sed -nE 's/^ +ack back [0-9.]+ us after the first start \(([0-9.]+) GB\/s sender-seen\).*/\1/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'G4 (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
    grep -hoE "longest RX_FWD pause [0-9.]+ us" $L.server.log | tr '\n' ' ' | cut -c1-600; echo
done
echo "RERUN: done"
