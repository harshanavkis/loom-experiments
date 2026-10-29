#!/usr/bin/env bash
# Is RDMA from V80 HBM (3.7 GB/s) bound by a fixed count of reads in flight?
# Little's law: BW = N x S / R. Vary S (the requester's max read request on
# rose's U280, e1:00.0) at runtime: 512, 256, 128 B. V80 -> amy host
# (landing_client --src-v80), and host -> amy host as the control; 1 MiB
# writes, 64 MiB a run, 3 runs. perf_rdma on both U280s, V80 loom-ce-prog2;
# MRRS 512 and the Loom images restored at the end.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_mrrs; mkdir -p $OUT
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
$C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA $V80_LOOM amy rose > $OUT/setup.log 2>&1
grep -E '^SETUP|FAILED' $OUT/setup.log; grep -q FAILED $OUT/setup.log && { echo "MRRS: setup failed"; exit 1; }
PORT=20400
for mrrs in 512 256 128 512; do
    case $mrrs in 512) v=2000;; 256) v=1000;; 128) v=0000;; esac
    on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000; sudo lspci -s e1:00.0 -vv | grep -oE 'MaxReadReq [0-9]+' | head -1"
    for src in v80 host; do
        PORT=$((PORT + 2)); L=$OUT/${src}_mrrs$mrrs_$PORT
        cflags=""; [ $src = v80 ] && cflags="--src-v80 1"
        on amy "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg 1048576 --reps 3 --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 3
        on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size 67108864 --msg 1048576 --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
        wait $sp
        echo "MRRS $mrrs, $src -> host: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
    done
done
$C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80_LOOM amy rose 2>&1 | grep -E '^SETUP|FAILED'
echo "MRRS: done $OUT"
