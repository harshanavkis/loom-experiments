#!/usr/bin/env bash
# 2026-10-28 02:55 (night, owner authorized testing): window-32 RDMA image one-way sender rate 11.5-11.9 vs 12.23 GB/s with
# window 16 (qpcurve 20261028_0239 vs 20261027_1738): bench or image? Same script back to back, ROUNDS=3: old image
# (perf_rdma-stamp-noila), new (perf_rdma-w32), old again. Prints AB_DONE.
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
for img in perf_rdma-stamp-noila perf_rdma-w32 perf_rdma-stamp-noila; do
    echo "== $(date -u +%H:%M) $img"
    ROUNDS=3 RDMA_IMG=$B/$img/hw/bitstreams/cyt_top.bit bash $X/bidir/run_qpcurve_20261027.sh 2>&1 | grep -E 'QPCURVE|LOSS|FAILED'
done
echo AB_DONE
