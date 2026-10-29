#!/usr/bin/env bash
# G6 repeat runs with rose's dmesg streamed (page faults = U280 TLB misses)
OUT=~/loom-experiments/sweeps/g6_sizes
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
run() {  # size reps port
  ssh rose.dos.cit.tum.de "sudo timeout 200 dmesg -w --time-format iso" > $OUT/dmesg_rose_$1_r$2.log 2>&1 &
  dpid=$!
  sleep 1
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 180 $NUMA -N 1 -m 1 ./ce_remote --server --size $1 --land-v80 --port $3" > $OUT/server_$1_r$2.log 2>&1 &
  spid=$!
  sleep 3
  (cd $BD && sudo timeout 180 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps $2 --port $3) > $OUT/client_$1_r$2.log 2>&1
  echo "size $1 reps $2 client exit $?"
  wait $spid; echo "server exit $?"
  sleep 2; kill $dpid 2>/dev/null; wait $dpid 2>/dev/null
}
run 16777216 20 19210
run 4194304 10 19212
