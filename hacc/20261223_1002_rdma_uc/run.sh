#!/usr/bin/env bash
# GPU-initiated RDMA at its best (command page uncached), after the Loom session of /home/harshanavkis/loom-experiments/hacc/20261223_0948_std_verify has given the server back
while tmux has-session -t "=hacc_std" 2>/dev/null; do sleep 2; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_0948_std_verify/start.log || { echo "NOT STARTED: the server was not restored" > /home/harshanavkis/loom-experiments/hacc/20261223_1002_rdma_uc/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_1002_rdma_uc DRV=/scratch/harshanavkis/loom-proj/hacc-two-rdma-k6.8.0-163 STAGE=/scratch/harshanavkis/loom-proj/hacc-stage-rdma BYTES=0 WINS= RDMA=0 LOGIN_BY=840 HOLD=5 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_1002_rdma_uc/start.log 2>&1
