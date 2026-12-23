#!/usr/bin/env bash
# the changed gpu_pair_run.sh with its new defaults (no STAGE, DRV or PACK given)
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='2026-12-23 12:00' OUT=/home/harshanavkis/loom-experiments/hacc/20261223_0948_std_verify BYTES=1 WINS=16 RCCL=1 RCCL_WHAT=loom LOGIN_BY=1500 HOLD=10 exec bash /home/harshanavkis/loom-experiments/hacc/gpu/start_when_logged_in.sh > /home/harshanavkis/loom-experiments/hacc/20261223_0948_std_verify/start.log 2>&1
