#!/usr/bin/env bash
# Reverse G6 into clara's V80, offset 0 vs 64, with clara's U280 C2H request count diffed per run
OUT=~/loom-experiments/v80_rx/reverse_g6_offset_req; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
req() { sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_hstats | awk '/request cnt C2H/ {r=$4} /beat cnt C2H/ {b=$4} END {print r, b}'; }
P=19460
for off in 0 64; do
  read r0 b0 < <(req)
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --land-v80 --land-offset $off --port $P) > $OUT/server_$off.log 2>&1 &
  spid=$!; sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps 8 --port $P" > $OUT/client_$off.log 2>&1
  wait $spid
  read r1 b1 < <(req)
  echo "== offset $off: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_$off.log $OUT/client_$off.log | tr '\n' ' ') C2H requests $((r1-r0)) for $((b1-b0)) beats = $(( (r1-r0) / 8 )) per copy"
  grep -E "^(ok|FAIL)" $OUT/server_$off.log | sed -E 's/.*copy ([0-9]+):.* ([0-9]+) of [0-9]+ words wrong.*\(([0-9.]+) GB\/s\)/\1:\3(\2)/' | tr '\n' ' '; echo
  P=$((P+2))
done
