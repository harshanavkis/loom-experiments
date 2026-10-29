#!/usr/bin/env bash
# E5: collectives at two ranks (amy = rank 0, rose = rank 1), data int32 in each V80's HBM.
#   Loom: ce_coll (Coyote examples/loom_ce/sw): one V80 program per rank (COPY through the window, SIGNAL, WAIT,
#         REDUCE), started by the CPU, which polls the program's last SIGNAL in host memory
#   RDMA: rdma_coll (~/loom-experiments/perf_rdma_landing): the CPU posts each step's WRITE (payload read from
#         V80 HBM, written into the peer's V80 HBM) and a flag WRITE; a V80 program waits for the peer's flag,
#         reduces, and signals host memory
# Collectives ag a2a rs ar_ring ar_direct bc; per-rank sizes 4 KiB, 64 KiB, 1 MiB, 16 MiB (the V80 window is
# 128 MiB: the layout takes 5S); K = 200 / 200 / 50 / 10 iterations per run, 6 runs (the first a warm-up).
# Waits for a running hw_rdma_loom job. Cards on the Loom images at the start and the end. rose's V80 is never
# reprogrammed.   bash ~/loom-experiments/e5/run_e5.sh     (on clara, in tmux)  -> e5/<time>/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
while tmux has-session -t =hw_rdma_loom 2>/dev/null && ! grep -q 'rdma_then_loom: done' /home/harshanavkis/loom-experiments/e4/run_rdma_then_loom_20261011.log; do sleep 30; done
OUT=/home/harshanavkis/loom-experiments/e5/$(date -u +%Y%m%d_%H%M); mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        grep -q FAILED $OUT/setup_$2.log || break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log; ! grep -q FAILED $OUT/setup_$2.log
}
COLLS="ag a2a rs ar_ring ar_direct bc"; SIZES="4096 65536 1048576 16777216"
md5sum $CE/ce_coll $T/rdma_coll | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=20600; first=1
echo "== $(date +%T) Loom"
for c in $COLLS; do for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/loom_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_coll --server --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_coll --client 131.159.102.20 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "loom $c $s: $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
    if [ $first = 1 ] && ! grep -q 'COLL PASS' $L.r1.log; then echo "first Loom point failed: stop"; exit 1; fi; first=0
done; done
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "e5: setup failed"; exit 1; }
first=1
for c in $COLLS; do for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/rdma_${c}_$s
    on amy "cd $T && sudo timeout 300 $N ./rdma_coll --server --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & sp=$!
    sleep 20
    on rose "cd $T && sudo timeout 270 $N ./rdma_coll --client 131.159.102.20 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "rdma $c $s: $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hoE 'RDMA COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
    if ! grep -q 'RDMA COLL PASS' $L.r1.log; then
        [ $first = 1 ] && { echo "first RDMA point failed: back to Loom and stop"; setup $U280_LOOM back; exit 1; }
        setup $U280_RDMA rdma_after_${c}_$s
    fi; first=0
done; done
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "e5: done $(date -Is) $OUT"
