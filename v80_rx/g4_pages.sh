#!/usr/bin/env bash
# G4 into rose host memory (node 1): huge pages vs regular 4 KiB pages
OUT=~/loom-experiments/v80_rx/g4_pages; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=19430
for mode in hpf reg; do
  flag=""; [ $mode = reg ] && flag="--reg"
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 $flag --port $P" > $OUT/server_$mode.log 2>&1 &
  spid=$!; sleep 3
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.21 --reps 8 --port $P) > $OUT/client_$mode.log 2>&1
  wait $spid
  echo "== $mode: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_$mode.log $OUT/client_$mode.log | tr '\n' ' ')"
  grep -E "^(ok|FAIL)" $OUT/client_$mode.log | sed -E 's/.*copy ([0-9]+): ([0-9]+) bytes, server saw the fence after ([0-9.]+) us, ([0-9]+) words wrong; CE ([0-9]+) cycles/\1 \3 \4 \5/' | awk '{printf "%s:%.2f/%.2f(%s) ", $1, 16777216/$2/1e3, 16777216/($4*4e-9)/1e9, $3}'; echo
  grep -m2 "loom_rx over" $OUT/server_$mode.log | tail -1
  P=$((P+2))
done
