#!/usr/bin/env bash
# 2026-10-24 (owner: "do the balboa thing"): (1) 4 ranks RDMA with ONE process per card (rdma_colln --rank 0,1 / 2,3, threads,
# build_lock c4008de1), noila image, the 24 points that fail with one process per rank; (2) then the 3-rank E5 RDMA part
# (registered + staged, fresh setup per point), restarted after it was stopped for (1); its Loom block is in
# e5_ptdma/20261024_1107_coll3.
X=/home/harshanavkis/loom-experiments
B=/home/harshanavkis/coyote-bitstreams
echo "== $(date -u +%T) 4 ranks RDMA, one process per card"
PARTS=rdma PROCPAIR=1 RT=$X/perf_rdma_landing/build_lock RARGS="--host --acked" RSIZES="4096 65536 1048576 8388608" \
  RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit bash $X/e5_ptdma/run_coll4.sh 2>&1 | tee $X/e5_ptdma/run_procpair4.log
echo "PROCPAIR4 DONE $(date -Is)"
echo "== $(date -u +%T) E5 3 ranks, RDMA part"
PARTS=rdma RVARS="hostacked hoststaged" PERPOINT=1 COLLS="ag a2a rs ar_ring" HOG_MIN=360 \
  LOOM_IMG=$B/loom-switch-stamp/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-stamp-noila/hw/bitstreams/cyt_top.bit \
  bash $X/e5_ptdma/run_coll3.sh 2>&1 | tee $X/e5_ptdma/run_coll3_stage_rdma.log
echo "CHAIN2 DONE $(date -Is)"
