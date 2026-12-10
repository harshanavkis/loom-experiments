#!/usr/bin/env bash
# Watch both U280 builds (dec10_arb, dec10_arb1g): stage changes, errors, a 30-min stall, each session's end.
H=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw
declare -A prev last done
for b in dec10_arb dec10_arb1g; do prev[$b]=$(wc -l < $H/$b/bitgen.log 2>/dev/null || echo 0); last[$b]=$(date +%s); done
echo "watching dec10_arb (line ${prev[dec10_arb]}) and dec10_arb1g (line ${prev[dec10_arb1g]}) $(date -u +%T)"
while true; do
    for b in dec10_arb dec10_arb1g; do
        [ -n "${done[$b]:-}" ] && continue
        L=$H/$b/bitgen.log
        n=$(wc -l < $L 2>/dev/null || echo 0)
        if [ "$n" -gt "${prev[$b]}" ]; then
            tail -n +$((prev[$b] + 1)) $L | head -n $((n - prev[$b])) | \
                grep -aE "^ERROR|FATAL|Starting (opt_design|place_design|route_design|phys_opt_design)|Running write_bitstream|write_bitstream completed|Timing constraints are not met" | \
                grep -avE "HLS 207" | sed "s/^/[$b] /" | cut -c1-200
            prev[$b]=$n; last[$b]=$(date +%s)
        fi
        [ $(( $(date +%s) - last[$b] )) -ge 1800 ] && { echo "[$b] STALL: bitgen.log unchanged for 30 min $(date -u +%T)"; last[$b]=$(date +%s); }
        tmux has-session -t =bit_$b 2>/dev/null || { echo "[$b] BUILD SESSION ENDED $(date -u +%T)"; done[$b]=1; }
    done
    [ -n "${done[dec10_arb]:-}" ] && [ -n "${done[dec10_arb1g]:-}" ] && exit 0
    sleep 30
done
