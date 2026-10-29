#!/usr/bin/env bash
# E4 like for like (owner 2026-10-11): the Section 2 dispatch / combine from amy into rose's HOST memory, where
# rose's CPU sees the signal and acks; sender busy until it has issued the signal, delivery = ack back - one-way flag.
#   Loom: ce_dispatch --land-host (rose acks by starting a one-entry V80 program; amy's V80 program sends,
#         as the measured E4), standard Loom images
#   RDMA: rdma_dispatch (amy's CPU posts one WRITE per message, payload read from amy's V80 HBM (--src-v80, the
#         default) or from host memory (--src-host); ordered: signal at once, completions collected after;
#         flush: completions first; send queue 32), perf_rdma-ackgap16 image
# 0 tokens (flag only) gives each system's one-way flag time. rose's V80 is never reprogrammed (no JTAG cable).
#   bash ~/loom-experiments/e4/run_e4_like.sh     (on clara, in tmux; waits for a running e2 fig8a sweep)
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
while tmux has-session -t =e2_fig8a 2>/dev/null && ! grep -q 'fig8a: done' /home/harshanavkis/loom-experiments/e2/run_e2_fig8a.log; do sleep 30; done
OUT=/home/harshanavkis/loom-experiments/e4/$(date -u +%Y%m%d_%H%M)_like; mkdir -p $OUT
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
POINTS="dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336"
md5sum $CE/ce_dispatch $T/rdma_dispatch | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=20100
echo "== $(date +%T) Loom (standard images)"
for p in $POINTS; do
    IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2)); L=$OUT/loom_${op}_t$tok
    on rose "cd $CE && sudo stdbuf -oL timeout 600 $N ./ce_dispatch --server --land-host --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $CE && sudo stdbuf -oL timeout 590 $N ./ce_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.client.log 2>&1
    wait $sp
    echo "loom $op $tok: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log) $(grep -hoE 'DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
done
echo "== $(date +%T) RDMA image"
setup $U280_RDMA rdma || { echo "e4 like: setup failed"; exit 1; }
for src in "" "--src-host"; do for mode in "" "--flush"; do
    for p in $POINTS; do
        IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2))
        L=$OUT/rdma_${op}_t${tok}_$( [ -n "$src" ] && echo host || echo v80 )_$( [ -n "$mode" ] && echo flush || echo ordered )
        on rose "cd $T && sudo timeout 300 $N ./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT $src" > $L.server.log 2>&1 & sp=$!
        sleep 3
        on amy "cd $T && sudo timeout 290 $N ./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT $src $mode" > $L.client.log 2>&1
        wait $sp
        echo "rdma $op $tok $src $mode: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log) $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
        grep -q 'RDMA DISPATCH PASS' $L.client.log && grep -q 'RDMA DISPATCH PASS' $L.server.log || setup $U280_RDMA rdma_after_$(basename $L)
    done
done; done
echo "== $(date +%T) back to the Loom image"
setup $U280_LOOM back
echo "e4 like: done $(date -Is) $OUT"
