#!/usr/bin/env bash
# Watch one Coyote build: watch_build1.sh <build dir> <tmux session name, e.g. bit_dec11_u55c>
# Stage changes, ERROR/CRITICAL WARNING lines, timing summaries, a 30-min stall, the session's end.
B=$1; S=$2; L=$B/bitgen.log
for i in $(seq 1 60); do [ -f $L ] && break; sleep 5; done
prev=$(wc -l < $L 2>/dev/null || echo 0); last=$(date +%s)
echo "watching $L (line $prev) $(date -u +%T)"
while true; do
    n=$(wc -l < $L 2>/dev/null || echo 0)
    if [ "$n" -gt "$prev" ]; then
        tail -n +$((prev + 1)) $L | head -n $((n - prev)) | \
            grep -aE "^ERROR|FATAL|CRITICAL WARNING: \[(Place|Route|Timing|DRC|Vivado 12-1411|Constraints)|Starting (synth_design|opt_design|place_design|route_design|phys_opt_design)|Running write_bitstream|write_bitstream completed|Post Routing Timing Summary|Timing constraints are not met" | \
            grep -avE "HLS 207" | cut -c1-200
        prev=$n; last=$(date +%s)
    fi
    [ $(( $(date +%s) - last )) -ge 1800 ] && { echo "STALL: bitgen.log unchanged for 30 min $(date -u +%T)"; last=$(date +%s); }
    tmux has-session -t "=$S" 2>/dev/null || { echo "BUILD SESSION ENDED $(date -u +%T)"; exit 0; }
    sleep 30
done
