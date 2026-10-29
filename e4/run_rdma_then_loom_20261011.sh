#!/usr/bin/env bash
# 2026-10-11: one pass over the image switches for Fig 8a (its RDMA half) and E4 like for like.
# Cards are on the RDMA image (perf_rdma-ackgap16) when this starts. RDMA clients wait 20 s for their server
# (--src-v80 sets up the V80 buffers before listening; Coyote's initRDMA client connects once).
#   1. Fig 8a RDMA: rdma_pingpong --src-v80, into ~/loom-experiments/e2/20261011_0901_fig8a (its Loom half is there)
#   2. E4 RDMA: rdma_dispatch, V80 / host source x ordered / flush, into e4/<time>_like
#   3. Loom images; E4 Loom: ce_dispatch --land-host, same dir
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
F8=/home/harshanavkis/loom-experiments/e2/20261011_0901_fig8a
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
md5sum $CE/ce_dispatch $T/rdma_dispatch $T/rdma_pingpong | tee $OUT/binaries.md5
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/; done
PORT=20300
echo "== $(date +%T) Fig 8a RDMA (--src-v80)"
for s in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2)); L=$F8/rdma_srcv80_$s
    on amy "cd $T && sudo timeout 150 $N ./rdma_pingpong --server --src-v80 --port $PORT --size $s" > $L.srv.log 2>&1 & sp=$!
    sleep 20
    on rose "cd $T && sudo timeout 120 $N ./rdma_pingpong --client 131.159.102.20 --src-v80 --port $PORT --size $s --out /tmp/rdma_srcv80_$s.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/rdma_srcv80_$s.txt" > $L.oneway_ns.txt
    echo "rdma $s: $(grep -E '^one-way' $L.cli.log) $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log || setup $U280_RDMA rdma_after_f8_$s
done
POINTS="dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336"
echo "== $(date +%T) E4 RDMA"
for src in "" "--src-host"; do for mode in "" "--flush"; do
    for p in $POINTS; do
        IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2))
        L=$OUT/rdma_${op}_t${tok}_$( [ -n "$src" ] && echo host || echo v80 )_$( [ -n "$mode" ] && echo flush || echo ordered )
        on rose "cd $T && sudo timeout 300 $N ./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT $src" > $L.server.log 2>&1 & sp=$!
        sleep 20
        on amy "cd $T && sudo timeout 270 $N ./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT $src $mode" > $L.client.log 2>&1
        wait $sp
        echo "rdma $op $tok ${src:-v80} ${mode:-ordered}: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log) $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
        grep -q 'RDMA DISPATCH PASS' $L.client.log && grep -q 'RDMA DISPATCH PASS' $L.server.log || setup $U280_RDMA rdma_after_$(basename $L)
    done
done; done
echo "== $(date +%T) Loom images"
setup $U280_LOOM loom || { echo "setup to Loom failed"; exit 1; }
for p in $POINTS; do
    IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2)); L=$OUT/loom_${op}_t$tok
    on rose "cd $CE && sudo stdbuf -oL timeout 600 $N ./ce_dispatch --server --land-host --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $CE && sudo stdbuf -oL timeout 590 $N ./ce_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.client.log 2>&1
    wait $sp
    echo "loom $op $tok: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log) $(grep -hoE 'DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
done
echo "rdma_then_loom: done $(date -Is) $OUT"
