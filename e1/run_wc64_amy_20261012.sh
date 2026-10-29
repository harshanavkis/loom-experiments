#!/usr/bin/env bash
# 2026-10-12 push ceiling Phase 0b: per-packet or per-byte? CPU threads store full 64 B lines (write-combining)
# into amy's U280 window, nothing programmed (ingress drops). 256 B bulk writes stop at ~41.7 M packets/s
# (10.6 GB/s); 64 B packets near 41.7 M/s => cost per packet in the U280 (H1/H2); clearly more => per byte (H3/H4).
set -u
B=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_wc64_amy; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
rsync -a $B/ amy.dos.cit.tum.de:$B/ || { echo "rsync to amy FAILED"; exit 1; }
for th in ${THREADS:-1 2 4 8 12 16 24}; do
    echo "== $(date +%T) $th threads"
    ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "cd $B && sudo timeout 60 $NUMA ./uwin_wc64 $th ${SECS:-3} ${FENCE:-16}" > $OUT/t$th.log 2>&1
    echo "   rc=$? $(grep -E '^wc64:|FAIL|rror' $OUT/t$th.log)"
done
echo "wc64_amy: done $(date -Is) $OUT"
