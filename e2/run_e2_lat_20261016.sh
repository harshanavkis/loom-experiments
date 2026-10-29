#!/usr/bin/env bash
# 2026-10-16 (owner: "i want latency numbers, per posting latencies"): E2 / Fig 8a again on today's images. Per round the
# client's CPU posts ONE transfer whose payload is the same msg-byte buffer in its V80's HBM (Loom: start the preloaded
# V80 program = COPY + SIGNAL, two CSR writes; RDMA: post the WRITE of the message, which the U280 reads from V80 memory,
# then the 8 B flag WRITE); it lands in the peer's host memory, whose CPU polls the flag and answers the same way.
# One-way = round trip / 2 (client clock); post = the client CPU's time inside the post call. 4000 counted rounds a
# point (Loom 10 runs x 400 after a warm-up run; RDMA 4000 after 100 warm-up).
#   1. U280_LOOM + loom-ce-rawin (V80): ce_pingpong --host
#   2. U280_RDMA, V80s kept: rdma_pingpong --src-v80 --read-ahead 0 (none), 2 (uwin_ra STRICT), 6 (WINDOW), both sides
#      + the same-data bandwidth point the 06:49 run lacked: run_e1_rdma CONTIGS=0 MAXMSGS=1024 RAS=0
#   3. the standard images back
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
V80_NEW=/home/harshanavkis/coyote-bitstreams/loom-ce-rawin/cyt_top.pdi
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp; E=/home/harshanavkis/loom-experiments/e1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_lat; mkdir -p $OUT; echo "out $OUT"
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 120 amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh "$1" "$2" amy rose > $OUT/setup_$3.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup_$3.log)" = 2 ] && { grep '^SETUP' $OUT/setup_$3.log; return 0; }
    grep -E '^SETUP|FAILED' $OUT/setup_$3.log; cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log; done; return 1; }
SIZES="0 64 256 1024 4096 8192 16384 65536 262144 1048576"
md5sum $CE/ce_pingpong $T/rdma_pingpong | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
echo "=== 1. Loom ($(date -u +%T))"; setup $U280_LOOM $V80_NEW loom || { echo "LAT: setup failed"; exit 1; }
PORT=19960
for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/loom_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_pingpong --server --host --port $PORT --size $s --runs 11" > $L.srv.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_pingpong --client 131.159.102.20 --host --port $PORT --size $s --runs 11 --out /tmp/lat_loom_$s.txt" > $L.cli.log 2>&1
    wait $sp; on rose "cat /tmp/lat_loom_$s.txt" > $L.oneway_ns.txt
    echo "loom $s: $(grep -E '^one-way' $L.cli.log | cut -c1-120) | $(grep -E '^post' $L.cli.log | cut -c1-80) | $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
done
echo "=== 2. RDMA ($(date -u +%T))"; setup $U280_RDMA - rdma || { echo "LAT: rdma setup failed"; exit 1; }
for ra in 0 2 6; do for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/rdma_ra${ra}_$s
    on amy "cd $T && sudo timeout 120 $N ./rdma_pingpong --server --src-v80 --read-ahead $ra --port $PORT --size $s --rounds 4100" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --src-v80 --read-ahead $ra --port $PORT --size $s --rounds 4100 --out /tmp/lat_rdma_${ra}_$s.txt" > $L.cli.log 2>&1
    wait $sp; on rose "cat /tmp/lat_rdma_${ra}_$s.txt" > $L.oneway_ns.txt
    echo "rdma ra$ra $s: $(grep -E '^one-way' $L.cli.log | cut -c1-120) | $(grep -E '^post' $L.cli.log | cut -c1-80) | $(grep -hoE 'RDMA PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log || setup $U280_RDMA - rdma_after_${ra}_$s
done; done
echo "=== 2b. same-data bandwidth, RDMA without read-ahead ($(date -u +%T))"
pick; RAS=0 CONTIGS=0 MAXMSGS=1024 RUN_CTR=1 SRCS=v80 DSTS="v80 host" MSGS="4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864" \
    REPS=10 V80_SETUP=- SKIP_STEP7=1 TAG=samedata_rdma_ra0 bash $E/run_e1_rdma_20261015.sh
echo "=== 3. standard images back ($(date -u +%T))"; setup $U280_LOOM $V80_LOOM std || echo "LAT: restore failed"
echo "LAT: done $(date -Is) $OUT"
