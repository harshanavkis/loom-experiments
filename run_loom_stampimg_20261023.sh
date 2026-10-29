#!/usr/bin/env bash
# While perf_rdma-stamp is still routing (2026-10-23, owner): 4 ranks Loom-only on loom-switch-stamp (4 QPs per card, the rdma_flow
# per-QP fix in this image), then the Loom block of the stamped 8 B breakdown. The night script is paused (SIGSTOP) meanwhile.
echo "LS $(date -u +%T) coll4 Loom on the stamp image"
PARTS=loom LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit bash /home/harshanavkis/loom-experiments/e5_ptdma/run_coll4.sh > /home/harshanavkis/loom-experiments/e5_ptdma/run_coll4_stampimg.log 2>&1; echo "LS coll4 exit $? ($(grep -E 'COLL4 (DONE|FAILED)' /home/harshanavkis/loom-experiments/e5_ptdma/run_coll4_stampimg.log))"
echo "LS $(date -u +%T) stamped breakdown, Loom block"
LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit RDMA_IMG=none bash /home/harshanavkis/loom-experiments/e2/run_stamps_20261022.sh > /home/harshanavkis/loom-experiments/e2/run_stamps_loom.log 2>&1; echo "LS stamps exit $? ($(grep -E 'BREAKDOWN (DONE|FAILED)' /home/harshanavkis/loom-experiments/e2/run_stamps_loom.log))"
echo "LS DONE $(date -u +%T)"
