#!/usr/bin/env bash
# Per-message traces of the Section 2 dispatch/combine runs (Fig 3a/b configurations), for the E8
# simulator validation: dispatch_bd with BD_DEBUG=1 prints every message's post and arrival time and
# every CTA's phase times for the first measured run of each token count, so each invocation
# (--iters 1) gives one traced run per token count; REPS invocations per configuration.
# BIN=dispatch_bd_ring (default; build_dispatch_bd_ring.sh) also logs every doorbell rung, outputs in
# bd_trace_ring/; BIN=dispatch_bd (as the paper runs) -> bd_trace/. Environment as bd_one.sh.
# ONLY=<substring>: just the configurations whose name contains it. TOKENS (default 1,16,128), OUT (output dir) override.
# 2026-10-22: TOKENS=1,4,16,64,128 OUT=$D/bd_trace_ring_20261022 for the model's send loops (e8-astrasim).
# Usage on steve: sudo bash ~/loom-experiments/gpu-posted/run_bd_trace.sh
set -uo pipefail
U=${SUDO_USER:-$(logname)}; UH=$(getent passwd "$U" | cut -d: -f6)
D=$UH/loom-experiments/gpu-posted; BIN=${BIN:-dispatch_bd_ring}; REPS=${REPS:-20}; TOKENS=${TOKENS:-1,16,128}
O=${OUT:-$D/$([ $BIN = dispatch_bd ] && echo bd_trace || echo bd_trace_ring)}
MPI=$(sudo -u "$U" nix build --no-link --print-out-paths nixpkgs#mpich | head -1)
NUMA=$(sudo -u "$U" nix build --no-link --print-out-paths nixpkgs#numactl | grep -v -- -man | head -1)/bin/numactl
ulimit -l unlimited
export HOME=$UH
source $HOME/loom-experiments/nvshmem-loopback/env.sh
export NVSHMEM_REMOTE_TRANSPORT=none NVSHMEM_IBGDA_NUM_RC_PER_PE=24 NVSHMEM_QP_DEPTH=8192 NVSHMEM_DISABLE_CUDA_VMM=1
mkdir -p $O
{
  echo "# $(date -Is) $(hostname)"
  for n in /sys/bus/pci/devices/0000:3b:00.{0,1}/net/*; do echo "# $(basename $n) mtu $(cat $n/mtu)"; done
  nvidia-smi --query-gpu=name,utilization.gpu,memory.used --format=csv,noheader | sed 's/^/# /'
} > $O/conditions.txt
CONFIGS=(
  "dispatch_local:--path local --H 7168"
  "dispatch_ordered-destL3:--path ordered --qp dest --nq 3 --post lane --H 7168"
  "dispatch_flush-warpL:--path flush --qp warp --post lane --H 7168"
  "dispatch_reap_ordered-destL3:--path ordered --qp dest --nq 3 --post lane --reap-inline --H 7168"
  "combine_local:--path local --combine --H 14336"
  "combine_ordered-destL3:--path ordered --qp dest --nq 3 --post lane --combine --H 14336"
  "combine_flush-warpL:--path flush --qp warp --post lane --combine --H 14336"
  "combine_reap_ordered-destL3:--path ordered --qp dest --nq 3 --post lane --reap-inline --combine --H 14336"
)
for C in "${CONFIGS[@]}"; do
  N=${C%%:*}; A=${C#*:}
  [[ $N == *${ONLY:-}* ]] || continue
  mkdir -p $O/$N
  echo "== $(date +%T) $N ($BIN)"
  for k in $(seq 1 $REPS); do
    F=$O/$N/run$k
    BD_DEBUG=1 timeout 300 $MPI/bin/mpiexec -n 2 $NUMA --cpunodebind=0 --membind=0 $D/$BIN $A --tokens $TOKENS --iters 1 \
      < /dev/null > $F.csv 2> $F.err || echo "run $k exit $?"
  done
done
echo "== $(date +%T) done"
