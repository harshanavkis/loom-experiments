#!/usr/bin/env bash
# Rerun, on the standard images (images.sh), everything measured on a stale
# image on 2026-10-07 (E1/E2 RDMA scripts used the 2026-08-20 perf_rdma; the
# E2 Loom V80 ping-pong ran on loom-ce-prog2):
#   1. E2 RDMA host<->host ping-pong on perf_rdma-ackgap16: bulk (one WRITE a
#      round), then --chunk 64 --sq 32 (the like-for-like of Loom's CPU path),
#      8 B .. 64 KiB, 2000 counted rounds; set up again after a failed case
#   2. E1 RDMA one-way, same cards: host->host, V80 HBM as the source (-> host,
#      -> V80 stamped) at the sending U280's max read request 512 B and 4 KiB
#   3. E2 Loom V80<->V80 ping-pong (ce_pingpong) on the Loom images
# Ends on the Loom images.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
CE=$C/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
STAMP=$(date -u +%Y%m%d_%H%M)
O2=/home/harshanavkis/loom-experiments/e2/${STAMP}_rdma_ackgap16; O1=/home/harshanavkis/loom-experiments/e1/${STAMP}_rdma_ackgap16
OL=/home/harshanavkis/loom-experiments/e2/${STAMP}_loom_rd64; mkdir -p $O2 $O1 $OL
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image, log; two tries
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $V80_LOOM amy rose > $2 2>&1
        grep -q FAILED $2 || break
    done
    grep -E '^SETUP|FAILED' $2; ! grep -q FAILED $2
}
echo "images: $(md5sum < $U280_RDMA | cut -c1-8) rdma, $(md5sum < $U280_LOOM | cut -c1-8) loom u280, $(md5sum < $V80_LOOM | cut -c1-8) v80; rdma_pingpong $(md5sum < $T/rdma_pingpong | cut -c1-8)"

# 1. E2 RDMA
PORT=22100
pp() {   # label, size, flags
    PORT=$((PORT + 2)); local L=$O2/$1_$2
    on amy "cd $T && sudo timeout 120 $N ./rdma_pingpong --server --port $PORT --size $2 $3" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --port $PORT --size $2 $3 --out /tmp/$1_$2.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/$1_$2.txt" > $L.oneway_ns.txt
    echo "E2 $1 $(grep -E '^one-way' $L.cli.log) | $(grep -hE 'posted' $L.cli.log $L.srv.log | sed 's/WRITEs //' | tr '\n' ' ')| $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log
}
setup $U280_RDMA $O2/setup.log || { echo "RERUN: setup failed"; exit 1; }
n=0
for mode in bulk chunk64_sq32; do
    flags=""; [ $mode = chunk64_sq32 ] && flags="--chunk 64 --sq 32"
    for size in 0 64 256 1024 4096 16384 65536; do
        n=$((n + 1))
        pp rdma_$mode $size "$flags" || setup $U280_RDMA $O2/setup_$n.log || { echo "RERUN: setup failed"; exit 1; }
    done
done

# 2. E1 RDMA (64 MiB a run, 3 runs; the sending U280 is rose's e1:00.0)
PORT=22300
for mrrs in 512 4096; do
    case $mrrs in 512) v=2000;; 4096) v=5000;; esac
    on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000; sudo lspci -s e1:00.0 -vv | grep -oE 'MaxReadReq [0-9]+' | head -1"
    for case in "host host 1048576" "v80 host 65536" "v80 host 1048576" "v80 host 16777216" "v80 v80 1048576" "v80 v80 16777216"; do
        set -- $case; src=$1; dst=$2; msg=$3
        PORT=$((PORT + 2)); L=$O1/${src}_to_${dst}_${msg}_mrrs${mrrs}
        sflags=""; [ $dst = v80 ] && sflags="--land-v80 --stamp"
        cflags=""; [ $src = v80 ] && cflags="--src-v80 1"
        on amy "cd $T && sudo timeout 120 $N ./land_server --size 67108864 --msg $msg --reps 3 --port $PORT $sflags" > $L.server.log 2>&1 & sp=$!
        sleep 3
        on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size 67108864 --msg $msg --reps 3 --gap-ms 50 --port $PORT --plain 1 $cflags" > $L.client.log 2>&1
        wait $sp
        echo "E1 MRRS $mrrs, $src -> $dst $msg: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)' $L.server.log)"
        grep -q 'LAND SERVER PASS' $L.server.log || { setup $U280_RDMA $L.setup.log; on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=$v:7000"; }
    done
done
on rose "sudo setpci -s e1:00.0 CAP_EXP+08.w=2000:7000"

# 3. E2 Loom V80 <-> V80
setup $U280_LOOM $OL/setup.log || { echo "RERUN: setup failed"; exit 1; }
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=22500
for size in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2))
    on amy "cd $CE && sudo timeout 90 $N ./ce_pingpong --server --port $PORT --size $size --runs 5" > $OL/srv_$size.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $CE && sudo timeout 90 $N ./ce_pingpong --client 131.159.102.20 --port $PORT --size $size --runs 5 --out /tmp/pp_$size.txt" > $OL/cli_$size.log 2>&1
    wait $sp
    on rose "cat /tmp/pp_$size.txt" > $OL/oneway_ns_$size.txt
    echo "E2 loom_v80 $(grep -E '^one-way' $OL/cli_$size.log) | $(grep -hoE 'PINGPONG (PASS|FAIL)' $OL/cli_$size.log $OL/srv_$size.log | tr '\n' ' ')"
done
echo "RERUN: done $(date -Is) $O2 $O1 $OL"
