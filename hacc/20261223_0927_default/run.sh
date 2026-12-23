#!/usr/bin/env bash
while tmux has-session -t "=hacc_rdma2" 2>/dev/null; do sleep 3; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_0902_rdma_best/start.log || { echo "NOT STARTED: the server was not restored" > /home/harshanavkis/loom-experiments/hacc/20261223_0927_default/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_0927_default DRV=/scratch/harshanavkis/loom-proj/hacc-two-k6.8.0-163 STAGE=/scratch/harshanavkis/loom-proj/hacc-stage-fastwr1 BYTES=1 WINS= LOGIN_BY=1800 HOLD=10 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_0927_default/start.log 2>&1
