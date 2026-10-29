#!/usr/bin/env bash
# Why small dispatches cost more than single puts (E8 model gap, 2026-10-09): ordered dispatch
# at 1-16 tokens with 1/3/8 QPs per destination, lane vs warp posting, and flush, H=7168.
# On the GPU host: sudo bash ~/loom-experiments/gpu-posted/run_qp_sweep.sh   (CSVs in bd_v2/qpsweep_*)
set -uo pipefail
U=${SUDO_USER:-$(logname)}; D=$(getent passwd "$U" | cut -d: -f6)/loom-experiments/gpu-posted
O=$D/bd_v2; T=1,2,4,8,16
run() { local n=$1; shift; echo "== $(date +%T) $n"; bash $D/bd_one.sh "$@" --H 7168 --tokens $T --iters 20 > $O/qpsweep_$n.csv 2> $O/qpsweep_$n.err; echo "exit=$?"; }
run ordered-nq3-lane --path ordered --qp dest --nq 3 --post lane
run ordered-nq1-lane --path ordered --qp dest --nq 1 --post lane
run ordered-nq8-lane --path ordered --qp dest --nq 8 --post lane
run ordered-nq3-warp --path ordered --qp dest --nq 3 --post warp
run flush-warpqp-lane --path flush --qp warp --post lane
run local --path local
echo "== $(date +%T) done"
