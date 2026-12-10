#!/usr/bin/env bash
# Watch a run_vm.sh run: watch_vm.sh <run dir glob suffix, e.g. vm_check> [stall s]
# Hosts up (ping every 15 s), new lines of run.log / guest.log / amy_vfu.log / rose.log filtered to events,
# amy/rose kernel errors every 60 s, stall (no log growth for STALL s), end (VM RUN DONE | VM FAILED).
mkdir -p /tmp/hvub-watch; SUF=$1; STALL=${2:-300}; T0=$(date +%s)
D=""; for i in $(seq 1 60); do
    D=$(ls -td $HOME/loom-experiments/jigsaw/*_$SUF 2>/dev/null | head -1)
    [ -n "$D" ] && [ $(stat -c %Y "$D") -ge $((T0 - 120)) ] && break; D=""; sleep 5; done
[ -n "$D" ] || { echo "WATCH: no new run dir *_$SUF"; exit 1; }
echo "watching $D"
declare -A seen; last_change=$(date +%s); lastsum=""; n=0
for h in amy rose; do timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > /tmp/hvub-watch/dmesg0_$h 2>/dev/null; done
while true; do
    for h in amy rose; do ping -c1 -W3 $h.dos.cit.tum.de > /dev/null 2>&1 || echo "HOST DOWN: $h $(date -u +%T)"; done
    sum=""
    for f in run.log guest.log amy_vfu.log rose.log; do
        [ -f "$D/$f" ] || continue
        l=$(wc -l < "$D/$f"); s=${seen[$f]:-0}; sum="$sum$l."
        if [ "$l" -gt "$s" ]; then
            tail -n +$((s + 1)) "$D/$f" | head -n $((l - s)) | \
                grep -aE '==|guest:|FAIL|VM RUN DONE|BUG|Oops|panic|Call Trace|rror|vfu: (device|guest|listening|BAR|layout)|refus|timed out|Killed' | \
                grep -avE 'guest: pci ' | sed "s/^/[$f] /" | cut -c1-220
            seen[$f]=$l
        fi
    done
    now=$(date +%s)
    [ "$sum" != "$lastsum" ] && { lastsum=$sum; last_change=$now; }
    [ $((now - last_change)) -ge $STALL ] && { echo "STALL: no log growth for $((now - last_change)) s $(date -u +%T)"; last_change=$now; }
    grep -qE 'VM RUN DONE|VM FAILED' "$D/run.log" 2>/dev/null && { echo "WATCH END $(date -u +%T)"; exit 0; }
    n=$((n + 1))
    if [ $((n % 4)) = 0 ]; then
        for h in amy rose; do
            s0=$(cat /tmp/hvub-watch/dmesg0_$h 2>/dev/null || echo 0)
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | tail -n +$((s0 + 1)) | grep -E 'BUG|Oops|panic|hung_task|blocked for more|IO_PAGE_FAULT|Call Trace|segfault'" 2>/dev/null | head -5 | sed "s/^/[dmesg $h] /"
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > /tmp/hvub-watch/dmesg0_$h 2>/dev/null
        done
    fi
    sleep 15
done
