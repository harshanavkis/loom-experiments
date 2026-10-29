#!/usr/bin/env bash
# V80 self-loop on rose: loom_ce copies HBM -> the V80's own window through the root complex
OUT=~/loom-experiments/sweeps/v80_self
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
for a in "1048576 5" "4194304 5" "16777216 5" "67108864 5" "16777216 20"; do
  set -- $a
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 120 $NUMA -N 0 -m 0 ./ce_local --self $1 $2" > $OUT/self_$1_x$2.log 2>&1
  echo "size $1 x$2 exit $?"
done
