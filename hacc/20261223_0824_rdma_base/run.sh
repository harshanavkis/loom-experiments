#!/usr/bin/env bash
# After the Loom run: the baseline, GPU-initiated RDMA on Coyote's own RDMA (perf_rdma image) on the same two U55Cs: probe, then 3 x lat, stream, moe
while tmux has-session -t "=hacc_fastwr2" 2>/dev/null; do sleep 3; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_0747_fastwr2/start.log || { echo "NOT STARTED: the server was not restored after the Loom run" > /home/harshanavkis/loom-experiments/hacc/20261223_0824_rdma_base/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_0824_rdma_base DRV=/scratch/harshanavkis/loom-proj/hacc-two-rdma-k6.8.0-163 STAGE=/scratch/harshanavkis/loom-proj/hacc-stage-rdma BYTES=0 WINS= RDMA=3 LOGIN_BY=1500 HOLD=0 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_0824_rdma_base/start.log 2>&1
