#!/usr/bin/env bash
# After the RDMA image with the ACK-gap fix (Coyote a6d3a4c4, build_oct24_rdma_ackgap) is staged as perf_rdma-ackgap:
#   1. rdma_mqp on amy/rose with the new image: 1-4 QPs x 64 KiB / 1 MiB, both ways then one way (the old image lost packets
#      both ways from 2 QPs at 1 MiB / 3 QPs at 64 KiB: e5_ptdma/20261024_1801_mqp)
#   2. E5 3 ranks, RDMA per point, completions once per step (registered + staged), all five collectives, new image
# Hosthog stays off while ~/loom-experiments/NO_HOG exists (owner 2026-10-24).
#   tmux new-session -d -s ackgap "bash /home/harshanavkis/loom-experiments/run_ackgap_chain_20261024.sh 2>&1 | tee /home/harshanavkis/loom-experiments/run_ackgap_chain.log"
set -u
X=/home/harshanavkis/loom-experiments
B=/home/harshanavkis/coyote-bitstreams
IMG=$B/perf_rdma-ackgap/hw/bitstreams/cyt_top.bit
echo "== $(date -u +%T) waiting for $IMG"
gone=0
until [ -f $IMG ]; do
    sleep 60
    if ! tmux has-session -t bit_build_oct24_rdma_ackgap 2>/dev/null; then
        gone=$((gone + 1)); [ $gone -ge 10 ] && { echo "ACKGAP CHAIN FAILED: build session gone, no staged image"; exit 1; }
    fi
done
sleep 30
echo "== $(date -u +%T) image staged: $(md5sum < $IMG | cut -c1-8); step 1: multi-QP test"
IMG=$IMG QPS='1 2 3 4' SIZES='65536 1048576' DIRS='both oneway' bash $X/e5_ptdma/run_mqp_20261024.sh 2>&1 | tee $X/e5_ptdma/run_mqp_ackgap.log
echo "== $(date -u +%T) step 2: E5 3 ranks, RDMA per step, new image"
PARTS=rdma RVARS='hoststep hoststagedstep' PERPOINT=1 COLLS='ag a2a rs ar_ring bc' HOG_MIN=300 \
  LOOM_IMG=$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit RDMA_IMG=$IMG \
  bash $X/e5_ptdma/run_coll3.sh 2>&1 | tee $X/e5_ptdma/run_coll3_ackgap.log
echo "ACKGAP CHAIN DONE $(date -Is)"
