#!/usr/bin/env bash
# Paced bidir on perf_rdma-pace32 (bidir_rdma sets the pacer with 32-bit stores).
set -u
TAG=$1; P=${2:-19820}; shift 2; GAPS=${*:-140 120 110 100}
D=/home/harshanavkis/loom-experiments/bidir
S=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/43ea0166-da9e-49bd-8c23-bee0d7be0599/scratchpad
WIN=${WIN:-16384}
for G in $GAPS; do
    sudo python3 $D/hsample.py 12 > $S/${TAG}_pace$G.hs & hp=$!
    OUT=$D/${TAG}_pace$G PORT=$P SX="--reps 6 --pace $G --pace-window $WIN" CX="--reps 6 --pace $G --pace-window $WIN" bash $D/bidir.sh > /dev/null 2>&1
    wait $hp
    echo "== pace $G window $WIN (port $P): $(sed 's/.*experiment: //' $D/${TAG}_pace$G/counters.txt)"
    grep -hE "mean of runs|FAIL|pacer:" $D/${TAG}_pace$G/*.log | sed 's/^/   /'
    P=$((P + 1))
done
