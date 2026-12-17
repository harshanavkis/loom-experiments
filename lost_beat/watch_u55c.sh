#!/usr/bin/env bash
# both resumed U55C builds: ends when an image is staged and in the HACC stage, or at the first trouble of either: ERROR, or no new log line for 30 min before the
# placed checkpoint exists (the hang of 12-17) / 75 min after it
H=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw; L=/home/harshanavkis/loom-experiments/lost_beat
while ! grep -q 'HACC STAGE' $L/stage_hacc.log 2>/dev/null; do
    for n in ${WATCH:-inc opt}; do B=$H/dec17_u55c_$n; tmux has-session -t "=bit_dec17_u55c_$n" 2>/dev/null || continue
        grep -m2 -E '^ERROR|Abnormal program termination' $B/bitgen.log && { echo "$n: BUILD ERROR"; exit 1; }
        q=$(( $(date +%s) - $(stat -c %Y $B/bitgen.log) )); lim=4500; [ -f $B/checkpoints/shell_placed.dcp ] || lim=1800
        [ $q -gt $lim ] && { echo "$n: NO LOG LINE for $((q / 60)) min: $(grep -E '^Phase|^Command' $B/bitgen.log | tail -1)"; exit 1; }
    done; sleep 60
done; cat $L/stage_u55c.log $L/stage_hacc.log
