#!/usr/bin/env bash
# 2026-10-25: clara's unbalanced DIMMs (node 0 7/8 channels, node 1 5/8) vs amy/rose (8/8): single-thread memcpy (the
# staging copy's 512 KiB pieces; 16 MiB = L3-sized source, 256 MiB = DRAM) and a PTDMA host -> host copy, per node.
# bench_env on/off; numactl -C <4 cores of the node> -m <node>.   -> ~/loom-experiments/membw/<time>.log
set -u
X=/home/harshanavkis/loom-experiments; BENV=$X/bench_env.sh; PQ=$X/ptdma_q; BDF=0000:e8:00.2; DEV=/dev/ptq_0000_e8_00_2
NU=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { timeout 300 ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
trap 'for h in amy rose clara; do on $h "$PQ/ptq_claim.sh release $BDF; $BENV off" > /dev/null 2>&1; done' EXIT
for h in amy rose clara; do on $h "$BENV on > /dev/null; $BENV show"; done
for h in amy rose clara; do on $h "$PQ/ptq_claim.sh claim $BDF" | sed "s/^/$h: /"; done
for rd in 1 2; do
    for hn in "amy 1 32-35" "rose 1 32-35" "clara 1 32-35" "clara 0 8-11"; do set -- $hn
        for b in 16777216 268435456; do
            echo "$1 node $2 round $rd: $(on $1 "$NU -C $3 -m $2 $X/membw/membw $b 524288 $([ $b -gt 16777216 ] && echo 10 || echo 50)")"
        done
        echo "$1 node $2 round $rd PTDMA: $(on $1 "$NU -C $3 -m $2 $PQ/ptq_bench --dev $DEV --sizes 1048576,16777216 --iters 50" | grep -E '^size' | awk '{printf "%s %s one copy p50 %s us | ", $1, $2, $9}')"
    done
done
echo "MEMBW DONE"
