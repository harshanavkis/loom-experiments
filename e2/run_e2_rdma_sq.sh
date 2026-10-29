#!/usr/bin/env bash
# E2, host to host, CPU at both ends: the like-for-like RDMA baseline for
# uwin_pingpong with a send queue, as any RDMA stack has: rdma_pingpong
# --chunk 64 --sq 32 (per round the CPU stores each 64 B chunk and posts one
# WRITE for it, then the 8 B flag WRITE; a post waits while 32 WRITEs are
# outstanding, until a completion frees a slot). 8 B .. 64 KiB, 2000 counted
# rounds; then bulk 64 KiB on a fresh stack (it failed in
# 20261007_2007_cpu_rdma; the 20261007_2056 rerun ran on a wedged stack).
# A failed case wedges the RoCE stack, so the cards are set up again after one.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80=$V80_LOOM
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_rdma_sq; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image, label; two tries
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $V80 amy rose > $OUT/setup_$2.log 2>&1
        grep -q FAILED $OUT/setup_$2.log || break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log; ! grep -q FAILED $OUT/setup_$2.log
}
PORT=21900
run() {   # label, size, flags
    PORT=$((PORT + 2)); local L=$OUT/$1_$2
    on amy "cd $T && sudo timeout 120 $N ./rdma_pingpong --server --port $PORT --size $2 $3" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --port $PORT --size $2 $3 --out /tmp/$1_$2.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/$1_$2.txt" > $L.oneway_ns.txt
    echo "$1 $(grep -E '^one-way' $L.cli.log) | $(grep -hE 'posted' $L.cli.log $L.srv.log | sed 's/WRITEs //' | tr '\n' ' ')| $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log
}
md5sum $T/rdma_pingpong
setup $U280_RDMA rdma || { echo "E2 SQ: setup failed"; exit 1; }
n=0
for c in "rdma_chunk64_sq32 0" "rdma_chunk64_sq32 64" "rdma_chunk64_sq32 256" "rdma_chunk64_sq32 1024" \
         "rdma_chunk64_sq32 4096" "rdma_chunk64_sq32 16384" "rdma_chunk64_sq32 65536" "rdma_bulk 65536"; do
    n=$((n + 1)); set -- $c
    flags="--chunk 64 --sq 32"; [ $1 = rdma_bulk ] && flags=""
    run $1 $2 "$flags" || { [ $n -lt 8 ] && { setup $U280_RDMA rdma_$n || { echo "E2 SQ: setup failed"; exit 1; }; }; }
done
setup $U280_LOOM back
echo "E2 SQ: done $(date -Is) $OUT"
