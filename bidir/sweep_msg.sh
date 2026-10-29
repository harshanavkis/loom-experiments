#!/usr/bin/env bash
# Stock bidir (perf_rdma on both U280s), clara client, both start at the
# barrier, one run per message size; clara's shell DMA counters
# (cyt_attr_hstats) are sampled every ~36 us for the whole run.
# Usage: sweep_msg.sh TAG [PORT0]   (logs: ~/loom-experiments/bidir/<TAG>_m<msg>/)
set -u
TAG=$1; PORT=${2:-19700}
D=/home/harshanavkis/loom-experiments/bidir
S=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/43ea0166-da9e-49bd-8c23-bee0d7be0599/scratchpad
for M in 4096 65536 1048576 16777216; do
  OUT=$D/${TAG}_m$M
  echo "== msg $M -> $OUT (port $PORT)"
  sudo python3 $D/hsample.py 12 > $S/${TAG}_m$M.hs &
  hp=$!
  OUT=$OUT PORT=$PORT SX="--reps 6 --msg $M" CX="--reps 6 --msg $M" bash $D/bidir.sh
  wait $hp
  PORT=$((PORT + 1))
done
