#!/usr/bin/env bash
# 2026-10-12 owner question: does Loom's ack window (TX_CTL: rdma packets in flight before an ack is needed; reset
# 16) hold back the push? Remote put amy V80 HBM -> amy U280 -> RoCE -> rose U280 -> rose HOST memory (host
# landing, no V80 receive cap), 64 MiB, 6 reps, client ack window 8 / 16 / 32 / 48 (rose's loom_rx ingress FIFO
# holds 64 packets, so <= ~60 is safe). Standard images, nothing reprogrammed.
set -u
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_ackwin_amy_rose; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
ROSE_IP=131.159.102.21; P=18610
for w in ${WINDOWS:-8 16 32 48}; do
    P=$((P + 1)); L=$OUT/win$w
    echo "== $(date +%T) window $w"
    on rose "cd $CE && sudo stdbuf -oL timeout 200 $NUMA ./ce_remote --server --size 67108864 --port $P" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $CE && sudo stdbuf -oL timeout 180 $NUMA ./ce_remote --client $ROSE_IP --reps 6 --window $w --port $P" > $L.client.log 2>&1
    echo "   client rc=$?"; wait $sp; echo "   server rc=$?"
    grep -E "ack window [0-9]+ packets" $L.client.log | head -1 | sed 's/^/   /'
    grep -E "^ok   copy" $L.client.log | sed -E 's/.*copy ([0-9]+):.*server: fence [0-9.]+ us after the first data \(([0-9.]+) GB\/s\).*CE ([0-9]+) cycles.*/   copy \1: lands \2 GB\/s, CE \3 cycles/'
    grep -E "waits over" $L.client.log | sed -E 's/.*waits over ([0-9]+) cycles: ack window ([0-9]+).*/   waits: \2 of \1 cycles on the ack window/'
    grep -hE "FAIL" $L.server.log $L.client.log | head -3
    grep -hoE "[0-9]+ words wrong" $L.client.log | grep -v "^0 " | head -3
    grep -hE "FAIL|rror|timed out" $L.client.log | head -3
done
echo "ackwin_amy_rose: done $(date -Is) $OUT"
