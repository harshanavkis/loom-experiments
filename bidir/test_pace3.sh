#!/usr/bin/env bash
set -u
TAG=$1; P=${2:-19840}
D=/home/harshanavkis/loom-experiments/bidir
S=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/43ea0166-da9e-49bd-8c23-bee0d7be0599/scratchpad
PA="--pace 130 --pace-window 16384"
run() {   # name, SX, CX, [SWAP]
    local name=$1 sx=$2 cx=$3 swap=${4:-0}
    sudo python3 $D/hsample.py 20 > $S/${TAG}_$name.hs & local hp=$!
    SWAP=$swap OUT=$D/${TAG}_$name PORT=$P SX="$sx" CX="$cx" bash $D/bidir.sh > /dev/null 2>&1
    wait $hp
    echo "== $name (port $P): $(sed 's/.*experiment: //' $D/${TAG}_$name/counters.txt)"
    for f in $D/${TAG}_$name/*.log; do
        r=$(grep -E "^(ok|FAIL)  +run" $f | sed -E 's/.*= ([0-9.]+) GB.*/\1/' | tr '\n' ' ')
        [ -n "$r" ] && echo "   $(basename $f .log): $(grep -h 'mean of runs' $f | sed 's/.*: //') | runs: $r"
        grep -h "pacer: landings" $f | sed "s/^/   $(basename $f .log) /"
    done
    P=$((P + 1))
}
run uni_c2r_armed   "--reps 21 --send 0 $PA"       "--reps 21 --peer-sends 0 $PA"
run uni_r2c_armed   "--reps 11 --peer-sends 0 $PA" "--reps 11 --send 0 $PA"
run uni_c2r_off     "--reps 21 --send 0"           "--reps 21 --peer-sends 0"
run bidir_pace130   "--reps 6 $PA"                 "--reps 6 $PA"
run swapped_pace130 "--reps 6 $PA"                 "--reps 6 $PA" 1
run clate_pace130   "--reps 6 $PA"                 "--reps 6 --delay-us 500 $PA"
run m16M_pace130    "--reps 6 --msg 16777216 $PA"  "--reps 6 --msg 16777216 $PA"
