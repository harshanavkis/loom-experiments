#!/usr/bin/env bash
# Reverse G6: rose V80 -> rose U280 -> RoCE -> clara U280 loom_rx -> clara V80 HBM
# (clara's U280 and V80 share socket 1; rose's V80 -> U280 hop crosses sockets)
OUT=~/loom-experiments/sweeps/g6_reverse
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
run() {  # size reps port
  (cd $BD && sudo timeout 60 $NUMA -N 1 -m 1 ./ce_remote --server --size $1 --land-v80 --port $3) > $OUT/server_$1_r$2.log 2>&1 &
  spid=$!
  sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 180 stdbuf -oL $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps $2 --port $3" 2>&1 \
    | python3 -u -c 'import sys,time; [print(f"{time.time():.6f} {l}", end="") for l in sys.stdin]' > $OUT/client_$1_r$2.log
  wait $spid; echo "size $1 reps $2 server exit $?"
}
run 1048576 5 19240
run 4194304 5 19242
run 16777216 20 19244
run 67108864 5 19246
