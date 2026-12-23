#!/usr/bin/env bash
# END is past the booking on purpose (gpu_pair_run.sh wants 13 min): the commands stop at 11:56:30, the server is given back right after; the owner: no restore needed if it does not fit
while tmux has-session -t "=hacc_rst2" 2>/dev/null; do sleep 1; done
grep -q '^SERVER RESTORED' /home/harshanavkis/loom-experiments/hacc/20261223_1039_rdma_stamps2/start.log || { echo "NOT STARTED: the server was not restored" > /home/harshanavkis/loom-experiments/hacc/20261223_1046_lean/start.log; exit 1; }
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:12' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_1046_lean BYTES=1 WINS= LOGIN_BY=600 HOLD=14 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_1046_lean/start.log 2>&1
