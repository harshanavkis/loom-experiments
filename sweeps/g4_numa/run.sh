#!/usr/bin/env bash
# G4 (rose host-memory landing) with rose's landing buffer on node 0 (the V80's socket) vs node 1 (the U280's)
OUT=~/loom-experiments/sweeps/g4_numa
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
run() {  # mem_node size reps port
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 180 $NUMA -N 1 -m $1 ./ce_remote --server --size $2 --port $4" > $OUT/server_m$1_$2.log 2>&1 &
  spid=$!
  sleep 3
  (cd $BD && sudo timeout 180 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps $3 --port $4) > $OUT/client_m$1_$2.log 2>&1
  echo "mem node $1 size $2: client exit $?"
  wait $spid; echo "server exit $?"
}
run 0 16777216 20 19220
run 1 16777216 20 19222
run 0 4194304 10 19224
run 1 4194304 10 19226
