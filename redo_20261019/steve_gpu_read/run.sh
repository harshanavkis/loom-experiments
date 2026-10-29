#!/usr/bin/env bash
# 2026-10-19: does a GPU limit a NIC's reads of its memory at small messages, as the V80 does (8 reads in flight)?
# steve: H200 (15:00.0) + CX-7 (3b:00.0/1, port0 <-> port1 cable), IOMMU identity (steve-rdma/check.sh). ib_write_bw, the
# same buffer re-sent (perftest default), 32 writes outstanding (-t 32), 3 s, GID 3; source GPU memory (--use_cuda=0
# --use_cuda_dmabuf) or host memory, destination host memory on port 1. Prints MiB/s per size.
set -uo pipefail
B=$HOME/loom-experiments/perftest-cuda/install/bin; GID=3; DUR=3; PORT=18600
OUT=$HOME/loom-experiments/redo_20261019/steve_gpu_read/results_$(date -u +%H%M).txt
GPU="--use_cuda=0 --use_cuda_dmabuf"
for src in host gpu; do for sz in 4096 8192 16384 65536 262144 1048576; do
  PORT=$((PORT+1)); cm=""; [ $src = gpu ] && cm="$GPU"
  timeout 40 $B/ib_write_bw -d mlx5_1 -x $GID -s $sz -t 32 -D $DUR -p $PORT > /tmp/sg_srv.txt 2>&1 &
  sleep 1
  out=$(timeout 40 $B/ib_write_bw -d mlx5_0 -x $GID -s $sz -t 32 -D $DUR -p $PORT $cm 127.0.0.1 2>&1); wait
  bw=$(echo "$out" | awk '$1=='$sz' {print $4" MiB/s "$5" Mpps"}')
  echo "$src -> host $sz: ${bw:-FAILED}" | tee -a $OUT
  [ -z "$bw" ] && echo "$out" | tail -4
done; done
echo "STEVE GPU READ: done $OUT"
