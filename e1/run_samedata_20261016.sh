#!/usr/bin/env bash
# 2026-10-16 (owner: "make sure the same data is used in both cases"): Loom push vs RDMA pull with IDENTICAL data per point:
# message size m, ONE m-byte source buffer in rose's V80 HBM re-sent by every message, min(64 MiB / m, 1024) messages a
# run, 10 runs, rose -> amy's V80 HBM (W-beat clock) and -> amy's host memory.
#   1. setup U280_LOOM + the WINDOW V80 image (loom-ce-rawin) on both hosts
#   2. Loom: regress step 7 (ce_remote --prog: the copy-engine program of `burst` copies of the same src to the same dst)
#      with --reps 10
#   3. RDMA: run_e1_rdma_20261015.sh CONTIGS=0 (every write re-sends the msg-byte source) MAXMSGS=1024, uwin_ra STRICT (2)
#      and WINDOW (6), V80_SETUP=- (the V80s keep loom-ce-rawin)
#   4. the standard images back (U280_LOOM + V80_LOOM)
C=/scratch/harshanavkis/loom-proj/Coyote; E=/home/harshanavkis/loom-experiments/e1; source /home/harshanavkis/loom-experiments/images.sh
V80_NEW=/home/harshanavkis/coyote-bitstreams/loom-ce-rawin/cyt_top.pdi
OUT=$E/$(date -u +%Y%m%d_%H%M)_samedata; mkdir -p $OUT; echo "out $OUT"
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 150 amy rose || exit 1
setup() { for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh "$1" "$2" amy rose > $OUT/setup_$3.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup_$3.log)" = 2 ] && { grep '^SETUP' $OUT/setup_$3.log; return 0; }
    grep -E '^SETUP|FAILED' $OUT/setup_$3.log; cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log; done; return 1; }
echo "=== 1. setup Loom + WINDOW V80 image ($(date -u +%T))"; setup $U280_LOOM $V80_NEW loom || { echo "SAMEDATA: setup failed"; exit 1; }
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"; CE=$C/examples/loom_ce/sw/build
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
landed() { grep -E '^(ok|FAIL) +copy' "$1" | sed -nE 's/.*after the first data \(([0-9.]+) GB\/s\).*/\1/p' | tr '\n' ' '; }
v80wbeat() { sed -nE 's/^ +trace: .*V80 W beats \+[0-9]+, first [0-9.]+ us, last [0-9.]+ us \(([0-9.]+) GB\/s\).*/\1/p' "$1" | tr '\n' ' '; }
echo "=== 2. Loom program puts, 10 runs ($(date -u +%T))"; PORT=19900; pick
for dst in v80 host; do for size in 4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864; do
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024; PORT=$((PORT + 2)); L=$OUT/loom_${dst}_$size
    lv=""; [ $dst = v80 ] && lv="--land-v80 --no-stamp --trace 2"
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $NUMA ./ce_remote --server $lv --size $size --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 280 $NUMA ./ce_remote --client 131.159.102.20 --reps 10 --burst $burst --prog --port $PORT" > $L.client.log 2>&1
    wait $sp
    if [ $dst = host ]; then land=$(landed $L.server.log); else land=$(v80wbeat $L.server.log); fi
    echo "loom -> $dst $size x $burst: landed $land| $(grep -cE '^FAIL' $L.client.log $L.server.log | tr '\n' ' ')FAIL lines"
done; done
echo "=== 3. RDMA, same data ($(date -u +%T))"
pick; RAS="2 6" CONTIGS=0 MAXMSGS=1024 RUN_CTR=1 SRCS=v80 DSTS="v80 host" MSGS="4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864" \
    REPS=10 V80_SETUP=- SKIP_STEP7=1 TAG=samedata_rdma HOG_MIN=90 bash $E/run_e1_rdma_20261015.sh
echo "=== 4. standard images back ($(date -u +%T))"; setup $U280_LOOM $V80_LOOM std || echo "SAMEDATA: restore failed"
echo "SAMEDATA: done $(date -Is) $OUT"
