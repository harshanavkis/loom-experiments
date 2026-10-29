#!/usr/bin/env bash
# Why does rdma_pingpong --chunk lose the flag WRITE at >= 4 KiB on perf_rdma
# (20261007_2056_rdma_chunk: all data landed, the flag never; the RoCE stack
# then wedged)? Burst length vs a 4 KiB-aligned flag offset:
#   size/chunk  posts  flag local / remote offset
#   2048/64      33     2048 / 6144   (unaligned)
#   3072/64      49     3072 / 7168   (unaligned)
#   4096/4096     2     4096 / 12288  (aligned)
#   4096/128     33     4096 / 12288  (aligned)
#   2048/32      65     2048 / 6144   (unaligned)
# A failed case wedges the stack, so the cards are set up again after one.
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
V80=$V80_LOOM
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_rdma_diag; mkdir -p $OUT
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
PORT=21800
run() {   # size, chunk
    PORT=$((PORT + 2)); local L=$OUT/diag_$1_$2
    on amy "cd $T && sudo timeout 60 $N ./rdma_pingpong --server --port $PORT --size $1 --chunk $2" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 60 $N ./rdma_pingpong --client 131.159.102.20 --port $PORT --size $1 --chunk $2" > $L.cli.log 2>&1
    wait $sp
    echo "diag $1/$2: $(grep -hE '^chunked' $L.cli.log) | $(grep -E '^one-way' $L.cli.log | grep -oE 'p50 [0-9]+') | $(grep -hE 'wrong' $L.srv.log $L.cli.log | tr '\n' ' ')| $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log
}
md5sum $T/rdma_pingpong
setup $U280_RDMA rdma || { echo "DIAG: setup failed"; exit 1; }
n=0
for c in "2048 64" "3072 64" "4096 4096" "4096 128" "2048 32"; do
    n=$((n + 1))
    run $c || { [ $n -lt 5 ] && { setup $U280_RDMA rdma_$n || { echo "DIAG: setup failed"; exit 1; }; }; }
done
setup $U280_LOOM back
echo "DIAG: done $(date -Is) $OUT"
