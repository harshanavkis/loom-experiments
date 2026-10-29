#!/usr/bin/env bash
# Stock bidir with BOTH cards' shell DMA counters sampled (clara local, rose over ssh).
set -u
TAG=$1; P=${2:-19900}
D=/home/harshanavkis/loom-experiments/bidir
S=/tmp/claude-1005/-scratch-harshanavkis-loom-proj/43ea0166-da9e-49bd-8c23-bee0d7be0599/scratchpad
run() {   # name, SX (rose = server), CX (clara = client)
    local name=$1 sx=$2 cx=$3
    sudo python3 $D/hsample.py 14 > $S/${TAG}_${name}_clara.hs & local hc=$!
    ssh -n rose.dos.cit.tum.de "sudo python3 $D/hsample.py 14 > /tmp/${TAG}_${name}_rose.hs" & local hr=$!
    sleep 1
    OUT=$D/${TAG}_$name PORT=$P SX="$sx" CX="$cx" bash $D/bidir.sh > /dev/null 2>&1
    wait $hc $hr
    ssh -n rose.dos.cit.tum.de "cat /tmp/${TAG}_${name}_rose.hs; rm -f /tmp/${TAG}_${name}_rose.hs" > $S/${TAG}_${name}_rose.hs
    echo "== $name (port $P): $(sed 's/.*experiment: //' $D/${TAG}_$name/counters.txt)"
    grep -h "mean of runs" $D/${TAG}_$name/*.log | sed 's/^/   /'
    P=$((P + 1))
}
for G in ${GAPS:-}; do run E_rose_light_g$G "--reps 6 --msg 65536 --msg-gap-us $G" "--reps 6 --msg 65536"; done
for G in ${CGAPS:-}; do run F_clara_light_g$G "--reps 6 --msg 65536" "--reps 6 --msg 65536 --msg-gap-us $G"; done
[ -n "${CGAPS:-}" ] && exit 0
[ -n "${GAPS:-}" ] && exit 0
[ -n "${ONLY_A:-}" ] && run A_rose_late500 "--reps 6 --delay-us 500" "--reps 6"
# both sides must use the same --msg (each looks for the peer's chunk markers at its own spacing)
run C_clara_paced94  "--reps 6 --msg 65536"                "--reps 6 --msg 65536 --msg-gap-us 7"
run D_rose_paced94   "--reps 6 --msg 65536 --msg-gap-us 7" "--reps 6 --msg 65536"
