#!/usr/bin/env bash
# ends when the staging session has staged the image, at the first ERROR, or after 2.5 h without a new log line
L=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw/dec17_u55c_hdrfix/bitgen.log; S=/home/harshanavkis/loom-experiments/lost_beat/stage_u55c.log
while tmux has-session -t "=bit_dec17_u55c_hdrfix" 2>/dev/null; do
    grep -m3 -E '^ERROR|CRITICAL ERROR|Abnormal program termination' "$L" 2>/dev/null && { echo "U55C BUILD ERROR"; exit 1; }
    [ $(( $(date +%s) - $(stat -c %Y "$L") )) -gt 9000 ] && { echo "U55C BUILD STALLED"; tail -3 "$L"; exit 1; }
    sleep 60
done
for i in $(seq 10); do grep -qE '^staged:|NOT staged|NO IMAGE' "$S" && break; sleep 30; done; cat "$S"
