#!/usr/bin/env bash
while tmux has-session -t "=hacc_why2" 2>/dev/null; do sleep 2; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_1011_why2/start.log || { echo "NOT STARTED: the server was not restored" > /home/harshanavkis/loom-experiments/hacc/20261223_1033_rdma_stamps/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_1033_rdma_stamps DRV=/scratch/harshanavkis/loom-proj/hacc-two-rdma-k6.8.0-163 STAGE=/scratch/harshanavkis/loom-proj/hacc-stage-rdma BYTES=0 WINS= RDMA=0 LOGIN_BY=800 HOLD=8 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_1033_rdma_stamps/start.log 2>&1
