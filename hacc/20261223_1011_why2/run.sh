#!/usr/bin/env bash
# second Loom session of the question "why is the two-way dispatch slow", after the RDMA session of /home/harshanavkis/loom-experiments/hacc/20261223_1002_rdma_uc has given the server back
while tmux has-session -t "=hacc_rdma3" 2>/dev/null; do sleep 2; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_1002_rdma_uc/start.log || { echo "NOT STARTED: the server was not restored" > /home/harshanavkis/loom-experiments/hacc/20261223_1011_why2/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_1011_why2 BYTES=1 WINS= LOGIN_BY=840 HOLD=9 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_1011_why2/start.log 2>&1
