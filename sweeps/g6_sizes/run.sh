#!/usr/bin/env bash
# G6 sizes: clara V80 -> rose V80 HBM, one server per size, fresh port each
OUT=~/loom-experiments/sweeps/g6_sizes
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
port=19200
for size in 1048576 4194304 16777216 67108864; do
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --server --size $size --land-v80 --port $port" > $OUT/server_$size.log 2>&1 &
  spid=$!
  sleep 3
  (cd $BD && sudo timeout 300 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps 5 --port $port) > $OUT/client_$size.log 2>&1
  echo "size $size client exit $?"
  wait $spid; echo "size $size server exit $?"
  port=$((port + 2))
done
