#!/usr/bin/env bash
# GPU-initiated put + quiet latency (NVSHMEM IBGDA, 1 thread) on steve under NIC-buffer
# placement knobs: where IBGDA keeps its work queues / doorbell record / CQs (GPU memory is on
# the GPU's socket, the NIC is on the other one) and PCIe relaxed ordering. Root (memlock), MPS.
# Usage on steve: sudo ~/loom-experiments/nvshmem-loopback/run_put_lat_knobs.sh
set -uo pipefail
D=/home/harshanavkis/loom-experiments/nvshmem-loopback
MPI=$(sudo -u harshanavkis nix build --no-link --print-out-paths nixpkgs#mpich | head -1)
ulimit -l unlimited
export HOME=/home/harshanavkis
source $D/env.sh
export CUDA_MPS_PIPE_DIRECTORY=/tmp/loom-mps-pipe CUDA_MPS_LOG_DIRECTORY=/tmp/loom-mps-log
mkdir -p $CUDA_MPS_PIPE_DIRECTORY $CUDA_MPS_LOG_DIRECTORY
nvidia-cuda-mps-control -d
trap 'echo quit | nvidia-cuda-mps-control' EXIT
OUT=$D/put_lat_knobs_steve.txt
{
  echo "# $(date -Is) $(nvidia-smi --query-gpu=name,driver_version --format=csv,noheader)"
  for cfg in "default" "NVSHMEM_IBGDA_FORCE_NIC_BUF_MEMTYPE=host" "NVSHMEM_IB_ENABLE_RELAXED_ORDERING=1" \
             "NVSHMEM_IBGDA_FORCE_NIC_BUF_MEMTYPE=host NVSHMEM_IB_ENABLE_RELAXED_ORDERING=1"; do
    echo "## shmem_put_latency $cfg"
    E=""; [ "$cfg" = default ] || E="$cfg"
    env $E NVSHMEM_REMOTE_TRANSPORT=none timeout 120 $MPI/bin/mpiexec -n 2 \
      $NVSHMEM_HOME/bin/perftest/device/pt-to-pt/shmem_put_latency -b 8 -e 64 -f 8 -n 10000 -w 1000
  done
} > $OUT 2>&1
echo "exit=$?  output: $OUT"
chown harshanavkis $OUT
