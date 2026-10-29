#!/usr/bin/env bash
# After build_oct07_rd64 (V80 shell: 64 reads in flight into the window; the
# static allows 32): stage + full regression + ce_prog (test_build.sh), then
# RDMA from V80 HBM again (perf_rdma on both U280s), the sending U280's max
# read request 512 B and 4 KiB: V80 -> amy host, V80 -> amy V80 (stamped),
# host -> host control. 64 MiB a run, 3 runs. Loom images back at the end.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80=$V80_LOOM
$C/scripts/fpga/test_build.sh ce build_oct07_rd64 loom-ce-rd64 /home/harshanavkis/loom-experiments/regress/20261007_loom-ce-prog2/metrics.tsv || { echo "RD64: test_build failed"; exit 1; }
[ -f $V80 ] || { echo "RD64: no $V80"; exit 1; }
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_rd64; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for try in 1 2; do
    $C/scripts/fpga/setup_loom_hosts.sh $U280_RDMA $V80 amy rose > $OUT/setup.log 2>&1
    grep -q FAILED $OUT/setup.log || break
done
grep -E '^SETUP|FAILED' $OUT/setup.log; grep -q FAILED $OUT/setup.log && { echo "RD64: setup failed"; exit 1; }
PORT=20600
for mrrs in 512 4096; do
    case $mrrs in 512) v=2000;; 4096) v=5000;; esac
    on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000; sudo lspci -s e1:00.0 -vv | grep -oE 'MaxReadReq [0-9]+' | head -1"
    for case in "v80 host 65536" "v80 host 1048576" "v80 host 16777216" "v80 v80 1048576" "v80 v80 16777216" "host host 1048576"; do
        set -- $case; src=$1; dst=$2; msg=$3
        PORT=$((PORT + 2)); L=$OUT/${src}_to_${dst}_${msg}_mrrs${mrrs}
        sflags=""; [ $dst = v80 ] && sflags="--land-v80 --stamp"
        cflags=""; [ $src = v80 ] && cflags="--src-v80 1"
        on amy "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg $msg --reps 3 --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
        sleep 3
        on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size 67108864 --msg $msg --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
        wait $sp
        echo "MRRS $mrrs, $src -> $dst $msg: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
    done
done
on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=2000:7000"
for try in 1 2; do
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $V80 amy rose > $OUT/setup_back.log 2>&1
    grep -q FAILED $OUT/setup_back.log || break
done
grep -E '^SETUP|FAILED' $OUT/setup_back.log
echo "RD64: done $(date -Is) $OUT"
