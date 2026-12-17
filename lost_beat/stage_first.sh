#!/usr/bin/env bash
# the first of the two resumed U55C builds with an image is staged (wait_build.sh); ends without one only when both have ended
C=/scratch/harshanavkis/loom-proj/Coyote; declare -A done
while [ ${#done[@]} -lt 2 ]; do
    for n in dec17_u55c_inc dec17_u55c_opt; do
        [ -n "${done[$n]:-}" ] && continue; tmux has-session -t "=bit_$n" 2>/dev/null && continue
        done[$n]=1; $C/scripts/fpga/wait_build.sh switch55 $n loom-u55c-w38hdr1g && exit 0
    done; sleep 30
done; echo "NO IMAGE from either build"; exit 1
