#!/usr/bin/env bash
# 2026-10-22: Section 2's send loops (bd_v2 fig3 configurations, untraced dispatch_bd) at 1, 4, 16, 64, 128 tokens
H=/home/harshanavkis/loom-experiments; O=$H/gpu-posted/bd_v2_t5_20261022
for V in "local:--path local" "reap_ordered-destL3:--path ordered --qp dest --nq 3 --post lane --reap-inline"; do
  N=${V%%:*}; A=${V#*:}
  echo "== $(date +%T) dispatch $N"; sudo bash $H/gpu-posted/bd_one.sh $A --H 7168 --tokens 1,4,16,64,128 --iters 20 > $O/dispatch_$N.csv 2> $O/dispatch_$N.err
  echo "== $(date +%T) combine $N";  sudo bash $H/gpu-posted/bd_one.sh $A --combine --H 14336 --tokens 1,4,16,64,128 --iters 20 > $O/combine_$N.csv 2> $O/combine_$N.err
done
echo "== $(date +%T) ALLDONE"
