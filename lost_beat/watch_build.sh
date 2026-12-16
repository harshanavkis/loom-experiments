#!/usr/bin/env bash
# wait for dec16_hdrfix: ends at the first ERROR, after 2.5 h without a new log line, or when the build ends (then wait_build.sh stages it)
C=/scratch/harshanavkis/loom-proj/Coyote; L=$C/examples/loom_switch/hw/dec16_hdrfix/bitgen.log
while tmux has-session -t "=bit_dec16_hdrfix" 2>/dev/null; do
    grep -m3 -E '^ERROR|CRITICAL ERROR|Abnormal program termination' "$L" 2>/dev/null && { echo "BUILD ERROR (session still there)"; exit 1; }
    [ $(( $(date +%s) - $(stat -c %Y "$L" 2>/dev/null || date +%s) )) -gt 9000 ] && { echo "BUILD STALLED: no log line for 2.5 h"; tail -3 "$L"; exit 1; }
    sleep 60
done
$C/scripts/fpga/wait_build.sh switch dec16_hdrfix loom-switch-w38hdr1g
