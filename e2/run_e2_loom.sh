#!/usr/bin/env bash
# E2, Loom: one-way latency rose V80 -> amy V80 (ce_pingpong, V80 clock),
# 8 B flag .. 64 KiB, 5 runs x 400 rounds (the first run a warm-up).
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_loom; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=21200
for size in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2))
    ssh -n amy.dos.cit.tum.de "cd $CE && sudo timeout 90 $N ./ce_pingpong --server --port $PORT --size $size --runs 5" > $OUT/srv_$size.log 2>&1 & sp=$!
    sleep 3
    ssh -n rose.dos.cit.tum.de "cd $CE && sudo timeout 90 $N ./ce_pingpong --client 131.159.102.20 --port $PORT --size $size --runs 5 --out /tmp/pp_$size.txt" > $OUT/cli_$size.log 2>&1
    wait $sp
    ssh -n rose.dos.cit.tum.de "cat /tmp/pp_$size.txt" > $OUT/oneway_ns_$size.txt
    echo "$(grep -E '^one-way' $OUT/cli_$size.log) | $(grep -hoE 'PINGPONG (PASS|FAIL)' $OUT/cli_$size.log $OUT/srv_$size.log | tr '\n' ' ')"
done
echo "E2 LOOM: done $OUT"
