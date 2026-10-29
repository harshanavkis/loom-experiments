#!/usr/bin/env bash
# E2 / Fig 8a, like for like (owner 2026-10-11): the message's source is the V80's HBM on both sides, it lands in the
# peer's HOST memory, and a CPU drives every round (one command: Loom = start a preloaded V80 program, two CSR
# writes; RDMA = post a WRITE) and polls the flag in host memory. Loom pushes the payload from V80 memory (stores
# through the window); RDMA's U280 reads it from V80 memory peer-to-peer. One-way = round trip / 2 on the client CPU.
#   Loom: ce_pingpong --host (Coyote examples/loom_ce/sw, standard Loom images)
#   RDMA: rdma_pingpong --src-v80 (~/loom-experiments/perf_rdma_landing, perf_rdma-ackgap16 image): a WRITE of the
#         message from V80 memory, then the 8 B flag WRITE from host memory (as Loom: a COPY, then a SIGNAL)
# Sizes: flag only, 64 B .. 64 KiB; ~2000 counted round trips each. rose's V80 has no JTAG cable: the V80s are
# never reprogrammed here (setup with V80 image '-' = driver reload only; they stay on loom-ce-rd64).
#   bash ~/loom-experiments/e2/run_e2_fig8a.sh        (on clara, in tmux)  -> e2/<time>_fig8a/
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e2/$(date -u +%Y%m%d_%H%M)_fig8a; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() {   # U280 image, label; V80s left as they are; two tries
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $OUT/setup_$2.log 2>&1
        grep -q FAILED $OUT/setup_$2.log || break
    done
    grep -E '^SETUP|FAILED' $OUT/setup_$2.log; ! grep -q FAILED $OUT/setup_$2.log
}
SIZES="0 64 256 1024 4096 16384 65536"
PORT=19960
md5sum $CE/ce_pingpong $T/rdma_pingpong | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
echo "== $(date +%T) Loom (cards on the standard Loom images since the 2026-10-10 E4 setup)"
for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/loom_host_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_pingpong --server --host --port $PORT --size $s --runs 6" > $L.srv.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_pingpong --client 131.159.102.20 --host --port $PORT --size $s --runs 6 --out /tmp/loom_host_$s.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/loom_host_$s.txt" > $L.oneway_ns.txt
    echo "loom $s: $(grep -E '^one-way' $L.cli.log) $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
done
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "fig8a: setup failed"; exit 1; }
for s in $SIZES; do
    PORT=$((PORT + 2)); L=$OUT/rdma_srcv80_$s
    on amy "cd $T && sudo timeout 120 $N ./rdma_pingpong --server --src-v80 --port $PORT --size $s" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --src-v80 --port $PORT --size $s --out /tmp/rdma_srcv80_$s.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/rdma_srcv80_$s.txt" > $L.oneway_ns.txt
    echo "rdma $s: $(grep -E '^one-way' $L.cli.log) $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log || setup $U280_RDMA rdma_after_$s
done
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "fig8a: done $(date -Is) $OUT"
