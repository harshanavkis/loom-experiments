#!/usr/bin/env bash
# E1 baseline: plain Coyote RDMA (perf_rdma image on both U280s, CPU-posted
# writes; the sender does not wait for completions: this image reports none) from rose to amy, source in rose's host
# memory or V80 HBM (landing_client --src-v80: the U280 reads the V80 peer-to-
# peer), destination amy's host memory or V80 HBM (land_server --land-v80
# --stamp: amy's V80 engine times the landing, as for Loom). 64 MiB per run,
# write sizes 4 KiB .. 64 MiB, 3 runs. Then the Loom image back and Loom's
# program puts (regress step 7) for the same-day comparison. Run in tmux.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_rdma; mkdir -p $OUT
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }

$C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA $V80_LOOM amy rose > $OUT/setup.log 2>&1
grep -E '^SETUP|FAILED' $OUT/setup.log; grep -q FAILED $OUT/setup.log && { echo "E1: setup failed, stopping"; exit 1; }
SIZE=67108864; PORT=20100
for dst in host v80; do for src in host v80; do for msg in 4096 16384 65536 262144 1048576 4194304 16777216 67108864; do
    PORT=$((PORT + 2)); L=$OUT/${src}_to_${dst}_$msg
    sflags=""; [ $dst = v80 ] && sflags="--land-v80 --stamp"
    cflags=""; [ $src = v80 ] && cflags="--src-v80 1"
    on amy "cd $T && sudo timeout 120 $N ./land_server --size $SIZE --msg $msg --reps 3 --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size $SIZE --msg $msg --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
    wait $sp
    echo "$src -> $dst $msg: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| posted $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)|[0-9]+ of [0-9]+ words wrong' $L.server.log | tr '\n' ' ')"
done; done; done
echo "=== Loom image back"
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80_LOOM amy rose 2>&1 | grep -E '^SETUP|FAILED'
STEPS=7 $C/examples/loom_switch/regress.sh $OUT/loom_step7 | grep -E '^-- '
echo "E1: done $(date -Is), $OUT"
