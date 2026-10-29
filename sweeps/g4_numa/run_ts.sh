#!/usr/bin/env bash
# G4 node-0 landing again, client lines wall-clock stamped (does the slow copy recur at a fixed interval?)
OUT=~/loom-experiments/sweeps/g4_numa
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 180 $NUMA -N 1 -m 0 ./ce_remote --server --size 16777216 --port 19230" > $OUT/server_m0_16777216_ts.log 2>&1 &
spid=$!
sleep 3
(cd $BD && sudo timeout 180 stdbuf -oL $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps 30 --port 19230) 2>&1 \
  | python3 -u -c 'import sys,time; [print(f"{time.time():.6f} {l}", end="") for l in sys.stdin]' > $OUT/client_m0_16777216_ts.log
wait $spid; echo "server exit $?"
