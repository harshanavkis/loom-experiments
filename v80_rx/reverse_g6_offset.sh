#!/usr/bin/env bash
# Reverse G6 into clara's V80: landing offset 0 (packets straddle 4 KiB pages) vs 64 (page-aligned)
OUT=~/loom-experiments/v80_rx/reverse_g6_offset; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=19450
for off in 0 64; do
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --land-v80 --land-offset $off --port $P) > $OUT/server_$off.log 2>&1 &
  spid=$!; sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps 8 --port $P" > $OUT/client_$off.log 2>&1
  wait $spid
  echo "== offset $off: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_$off.log $OUT/client_$off.log | tr '\n' ' ')"
  grep -E "^(ok|FAIL)" $OUT/server_$off.log | sed -E 's/.*copy ([0-9]+):.* ([0-9]+) of [0-9]+ words wrong.*\(([0-9.]+) GB\/s\)/\1:\3(\2)/' | tr '\n' ' '; echo
  awk '/copy 3:/{f=1} f&&c<4{print; c++}' $OUT/server_$off.log | tail -3
  P=$((P+2))
done
