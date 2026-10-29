#!/usr/bin/env bash
# Reverse G6 only (rose V80 -> clara V80): SIZE, REPS, GAP_MS, OUT from the environment
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
R=rose.dos.cit.tum.de; P=${PORT:-19560}
mkdir -p $OUT
(cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --server --size $SIZE --land-v80 --port $P $SX) > $OUT/server.log 2>&1 &
spid=$!; sleep 3
ssh $R "cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps $REPS --window 16 --port $P ${GAP_MS:+--gap-ms $GAP_MS} $CX" > $OUT/client.log 2>&1
wait $spid
echo "== $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server.log $OUT/client.log | tr '\n' ' ')"
paste -d' ' <(grep -E "^(ok|FAIL) +copy" $OUT/server.log | sed -E "s/.*copy ([0-9]+):.* ([0-9]+) of [0-9]+ words wrong.*\(([0-9.]+) GB\/s\) at t=([0-9.]+) ms/c\1 \3@\4ms bad=\2/") \
            <(grep "shell:" $OUT/server.log | sed -E 's/.*MMU completion wait ([0-9]+).*/cmpl \1/') \
            <(grep "rdma packets" $OUT/client.log | sed -E 's/.*ingress: [0-9]+ bursts, ([0-9]+) rdma packets.*/pkts \1/') | awk '{printf "%s %s %s %s | ", $1, $2, $5, $7} NR%4==0 {print ""} END {print ""}'
grep -E "^(ok|FAIL) +copy|rdma packets" $OUT/client.log
