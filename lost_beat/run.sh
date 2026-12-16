#!/usr/bin/env bash
# One after the other, rose = receiver, amy = sender (loom_scatter.cpp); stops at the first failure and saves both cards' counters.
#   run.sh <outdir> <label:mode:threads-or-engines:rounds>...     dma: the engine list is set here (amy's node 1)
set -u
O=$1; shift; B=/home/harshanavkis/loom-experiments/lost_beat/bin; mkdir -p $O; PORT=${PORT:-19300}
ENG=(/dev/ptq_0000_e8_00_2 /dev/ptq_0000_e9_00_2 /dev/ptq_0000_c3_00_2 /dev/ptq_0000_c4_00_2 /dev/ptq_0000_a1_00_2 /dev/ptq_0000_a2_00_2 /dev/ptq_0000_82_00_2 /dev/ptq_0000_83_00_2)
on() { ssh -o ConnectTimeout=15 -o BatchMode=yes -n $1 "$2"; }
ns() { for h in amy rose; do echo "$h: $(on $h 'sudo cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats' | tr -s ' ' | tr '\n' ';')"; done; }
for j in "$@"; do
    IFS=: read -r l mode n r <<< "$j"; PORT=$((PORT + 4)); x="--threads $n"; T=$((120 + r))
    [ $mode = dma ] && x="--ptq $(IFS=,; echo "${ENG[*]:0:$n}")"
    echo "== $(date -u +%T) $l: $mode $n, $r rounds"; ns > $O/$l.nstats_before
    on rose "cd $B && LD_LIBRARY_PATH=$B timeout $((T + 20)) taskset -c 24-47 ./loom_scatter --server --port $PORT" > $O/$l.rose.log 2>&1 & s=$!
    sleep 3
    on amy "cd $B && LD_LIBRARY_PATH=$B timeout $T taskset -c 24-47 ./loom_scatter --client 131.159.102.21 --port $PORT --mode $mode $x --rounds $r ${EXTRA:-}" > $O/$l.amy.log 2>&1; rc=$?
    wait $s; sr=$?; ns > $O/$l.nstats_after
    grep -E '^(FAIL|[0-9]+ rounds)|LOOM SCATTER' $O/$l.amy.log
    grep -E '^FAIL|wrong words|shift|late|no flag|SCATTER SERVER FAIL' $O/$l.rose.log | head -12
    [ $rc = 0 ] && [ $sr = 0 ] || { echo "RUN END: $l failed (client rc $rc, server rc $sr), stopped"; exit 1; }
done
echo "RUN END: all passed"
