#!/usr/bin/env bash
# Reverse G6 with the static fix on both V80s: rose V80 -> rose U280 -> RoCE -> clara U280 -> clara V80 HBM
OUT=~/loom-experiments/v80_rx/reverse_g6_fixed; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=19410
for a in "16777216 8" "67108864 5"; do
  set -- $a
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size $1 --land-v80 --port $P) > $OUT/server_$1.log 2>&1 &
  spid=$!; sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps $2 --port $P" > $OUT/client_$1.log 2>&1
  wait $spid
  echo "== $1: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_$1.log $OUT/client_$1.log | tr '\n' ' ')"
  grep -E "^(ok|FAIL)" $OUT/server_$1.log | sed -E 's/.*copy ([0-9]+):.* ([0-9]+) of [0-9]+ words wrong.*\(([0-9.]+) GB\/s\)/\1:\3(\2)/' | tr '\n' ' '; echo
  P=$((P+2))
done
