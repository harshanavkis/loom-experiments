#!/usr/bin/env bash
# Reverse G6 into clara's V80 (static_axc): sender ack window 16 / 32 / 64
OUT=${OUTDIR:-~/loom-experiments/v80_rx/reverse_g6_window}; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=${PORT0:-19470}
for w in ${WINDOWS:-16 32 64}; do
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --land-v80 --port $P) > $OUT/server_w$w.log 2>&1 &
  spid=$!; sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps 8 --window $w --port $P" > $OUT/client_w$w.log 2>&1
  wait $spid
  echo "== window $w: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_w$w.log $OUT/client_w$w.log | tr '\n' ' ') $(grep -m1 'ack window' $OUT/client_w$w.log)"
  grep -E "^(ok|FAIL)" $OUT/server_w$w.log | sed -E 's/.*copy ([0-9]+):.* ([0-9]+) of [0-9]+ words wrong.*\(([0-9.]+) GB\/s\)/\1:\3(\2)/' | tr '\n' ' '; echo
  awk '/copy 3:/{f=1} f&&c<3{print; c++}' $OUT/server_w$w.log | tail -2 | cut -c1-200
  awk '/copy 3:/{f=1} f&&c<3{print; c++}' $OUT/client_w$w.log | tail -2 | cut -c1-200
  P=$((P+2))
done
