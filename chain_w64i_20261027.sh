#!/usr/bin/env bash
# 2026-10-27 (owner: "why don't you run it once? also does perf_rdma with 64 work?"): 1. the window-64 RDMA image, RDMA only
# (chain_rdma_w64_20261027.sh: Fig 8 a/b RDMA + 256 B READs); 2. the full regression on loom-switch-w64i (incremental build,
# ctrl-clock WNS -1.464, 26,878 failing endpoints) vs read build 3. Note: get_bench now defaults to start depth 16.
X=/home/harshanavkis/loom-experiments; C=/scratch/harshanavkis/loom-proj/Coyote
export LOOM_HOG="off (NO_HOG)"
echo "CHAIN start $(date -Is)"
bash $X/chain_rdma_w64_20261027.sh > $X/chain_rdma_w64_20261027b.log 2>&1
grep -E "FIG9S|RDCHUNK|CHAIN DONE" $X/chain_rdma_w64_20261027b.log
echo "CHAIN rdma done $(date -Is)"
COMPARE=$X/regress/20261026_loom-switch-reads3_r3/metrics.tsv bash $C/examples/loom_switch/regress.sh \
    $X/regress/$(date -u +%Y%m%d_%H%M)_loom-switch-w64i --setup /home/harshanavkis/coyote-bitstreams/loom-switch-w64i/hw/bitstreams/cyt_top.bit none \
    > $X/regress/regress_w64i.log 2>&1
tail -n 4 $X/regress/regress_w64i.log
echo "CHAIN DONE $(date -Is)"
