#!/usr/bin/env bash
# perf_rdma-pace32 (N_HOST_RD_OUTSTANDING=32 + landing pacer) on both U280s.
# Usage: test_pace.sh TAG [PORT0]; logs ~/loom-experiments/bidir/<TAG>_*,
# clara's hstats samples in the session scratchpad.
set -u
TAG=$1; P=${2:-19800}
D=/home/harshanavkis/loom-experiments/bidir
S=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/43ea0166-da9e-49bd-8c23-bee0d7be0599/scratchpad
WIN=16384

run() {   # name, SX, CX, [SWAP]
    local name=$1 sx=$2 cx=$3 swap=${4:-0}
    sudo python3 $D/hsample.py 12 > $S/${TAG}_$name.hs &
    local hp=$!
    SWAP=$swap OUT=$D/${TAG}_$name PORT=$P SX="$sx" CX="$cx" bash $D/bidir.sh > /dev/null 2>&1
    wait $hp
    echo "== $name (port $P): $(sed 's/.*experiment: //' $D/${TAG}_$name/counters.txt)"
    grep -hE "mean of runs|FAIL|pacer: landings" $D/${TAG}_$name/*.log | sed 's/^/   /'
    P=$((P + 1))
}

# acceptance: one-way, pacer off
run uni_clara_to_rose "--reps 6 --send 0" "--reps 6 --peer-sends 0"
run uni_rose_to_clara "--reps 6 --peer-sends 0" "--reps 6 --send 0"
# fix 1 alone (pacer off)
run bidir             "--reps 6" "--reps 6"
run bidir_swapped     "--reps 6" "--reps 6" 1
run bidir_clara_late  "--reps 6" "--reps 6 --delay-us 500"
# fix 1 + pacer on both sides
for G in 120 110 100; do
    run bidir_pace$G "--reps 6 --pace $G --pace-window $WIN" "--reps 6 --pace $G --pace-window $WIN"
done
# one-way with the pacer armed: must stay at line rate (never paced)
run uni_clara_to_rose_pace110 "--reps 6 --send 0 --pace 110 --pace-window $WIN" "--reps 6 --peer-sends 0 --pace 110 --pace-window $WIN"
