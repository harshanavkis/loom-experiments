#!/usr/bin/env bash
# E2, host to host, CPU at both ends: the like-for-like RDMA baseline for
# uwin_pingpong (Loom: CPU stores, 64 B write-combined lines, then the flag
# store). rdma_pingpong --chunk 64: per round the CPU stores each 64 B chunk
# and posts one RDMA WRITE for it, then an 8 B flag WRITE. 8 B .. 64 KiB,
# 2000 counted rounds; then one bulk 64 KiB rerun (it timed out in
# 20261007_2007_cpu_rdma). Waits for tmux regress_rd64 to release the cards.
while tmux has-session -t regress_rd64 2>/dev/null; do sleep 30; done
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80=$V80_LOOM
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_rdma_chunk; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image; two tries (rose's V80 JTAG hangs once in a while)
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 $V80 amy rose > $OUT/setup_$2.log 2>&1
        grep -q FAILED $OUT/setup_$2.log || break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log; ! grep -q FAILED $OUT/setup_$2.log
}
run() {   # label, port, size, extra flags
    on amy "cd $T && sudo timeout 120 $N ./rdma_pingpong --server --port $2 --size $3 $4" > $OUT/$1_srv_$3.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --port $2 --size $3 $4 --out /tmp/$1_$3.txt" > $OUT/$1_cli_$3.log 2>&1
    wait $sp
    on rose "cat /tmp/$1_$3.txt" > $OUT/$1_oneway_ns_$3.txt
    echo "$1 $(grep -E '^one-way' $OUT/$1_cli_$3.log) | $(grep -hoE 'PINGPONG (PASS|FAIL)' $OUT/$1_cli_$3.log $OUT/$1_srv_$3.log | tr '\n' ' ')"
}
md5sum $T/rdma_pingpong
setup $U280_RDMA rdma || { echo "E2 CHUNK: setup failed"; exit 1; }
PORT=21700
for size in 0 64 256 1024 4096 16384 65536; do PORT=$((PORT + 2)); run rdma_chunk64 $PORT $size "--chunk 64"; done
PORT=$((PORT + 2)); run rdma_bulk_rerun $PORT 65536 ""
setup $U280_LOOM back
echo "E2 CHUNK: done $(date -Is) $OUT"
