#!/usr/bin/env bash
# ce_remote --bidir between rose (server) and clara (client), pinned to node 1.
#   bidir.sh OUTDIR PORT SIZE REPS "<rose extra args>" "<clara extra args>"
set -u
B=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
OUT=$1; PORT=$2; SIZE=$3; REPS=$4; RA=$5; CA=$6
mkdir -p "$OUT"
ssh rose.dos.cit.tum.de "cd $B && sudo timeout 600 $NUMA -N 1 -m 1 ./ce_remote --bidir-server --port $PORT --size $SIZE --reps $REPS $RA" > "$OUT/rose.log" 2>&1 &
SPID=$!
sleep 3
sudo timeout 600 $NUMA -N 1 -m 1 "$B/ce_remote" --bidir-client 131.159.102.21 --port $PORT --size $SIZE --reps $REPS $CA > "$OUT/clara.log" 2>&1
wait $SPID
for h in clara rose; do echo "== $h"; grep -E "^(ok|FAIL)|PASS|FAIL$|rror" "$OUT/$h.log" | cut -c1-200; done
