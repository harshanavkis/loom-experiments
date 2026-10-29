#!/usr/bin/env bash
# 2026-10-13 push ceiling: does the root complex deliver 512 B writes INTO the U280, and does the U280 take
# bulk faster in bigger packets? rose V80 -> rose U280 -> RoCE -> amy U280 loom_rx, which lands into amy's OWN
# uwin (ce_remote --land-self: exported + imported back, no window programmed): amy's U280 writes (MPS 512) go
# up to the root complex and back down into amy's U280, where loom_ingress drops them and counts bursts and
# beats. No loop: amy's ingress only drops, so its inbound never waits on its own outbound. Standard images.
set -u
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_landself; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/ || { echo "rsync to $h FAILED"; exit 1; }; done
AMY_IP=131.159.102.20; P=18710
for size in ${SIZES:-67108864 16777216}; do
    P=$((P + 2)); L=$OUT/self_$size
    echo "== $(date +%T) $size B copies, rose V80 -> amy U280's own uwin"
    on amy "cd $CE && sudo stdbuf -oL timeout 200 $NUMA ./ce_remote --server --land-self --size $size --port $P" > $L.server.log 2>&1 & sp=$!
    sleep 5
    on rose "cd $CE && sudo stdbuf -oL timeout 180 $NUMA ./ce_remote --client $AMY_IP --reps 5 --port $P" > $L.client.log 2>&1
    echo "   client rc=$?"; wait $sp; echo "   server rc=$?"
    grep -E "own uwin:|FAIL|rror|fence .* us after|stalled" $L.server.log | head -20 | sed 's/^/   /'
    grep -E "^ok   copy|FAIL|rror" $L.client.log | head -6 | sed 's/^/   /'
done
echo "landself: done $(date -Is) $OUT"
