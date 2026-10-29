#!/usr/bin/env bash
# rose U280 (perf_rdma image, landing_client) -> clara U280 (loom_switch, ce_remote --passive --land-v80)
# -> clara V80 HBM. OUT, REPS, GAP_MS [, PORT, SIZE, MSG, SX] from the environment
# (SX=--discard: the V80 window answers the writes without HBM).
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
B=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=${PORT:-19590}; SIZE=${SIZE:-16777216}; MSG=${MSG:-1048576}
mkdir -p $OUT
(cd $BD && sudo timeout 120 $NUMA -N 1 -m 1 ./ce_remote --passive --land-v80 --size $SIZE --msg $MSG --reps $REPS --port $P $SX) > $OUT/server.log 2>&1 &
spid=$!; sleep 3
ssh rose.dos.cit.tum.de "cd $B && sudo timeout 120 $NUMA -N 1 -m 1 ./landing_client 131.159.102.22 --size $SIZE --msg $MSG --reps $REPS --gap-ms $GAP_MS --port $P" > $OUT/client.log 2>&1
wait $spid
grep -E "run [0-9]+:|words wrong|V80 window|axi_main|DISCARD|PASS|FAIL" $OUT/server.log | cut -c1-230
