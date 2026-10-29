#!/usr/bin/env bash
# Forward G6 only (clara V80 -> rose V80): SIZE, REPS, GAP_MS, OUT [PORT SX CX] from the environment
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
R=rose.dos.cit.tum.de; P=${PORT:-19562}
mkdir -p $OUT
ssh $R "cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --server --size $SIZE --land-v80 --port $P $SX" > $OUT/server.log 2>&1 &
spid=$!; sleep 3
(cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps $REPS --window 16 --port $P ${GAP_MS:+--gap-ms $GAP_MS} $CX) > $OUT/client.log 2>&1
wait $spid
echo "== $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server.log $OUT/client.log | tr '\n' ' ')"
grep -E "^(ok|FAIL) +copy|rdma packets|ack window|CE out bp|W wait" $OUT/client.log
