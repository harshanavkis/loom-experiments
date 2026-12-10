#!/usr/bin/env bash
# Watch a log on clara: watch_log.sh <log> <end regex> [stall s]
# Hosts up (ping every 15 s), new log lines filtered to events, amy/rose kernel errors every 60 s, stall.
mkdir -p /tmp/hvub-watch; LOG=$1; END=$2; STALL=${3:-300}; S=/tmp/hvub-watch
for i in $(seq 1 60); do [ -f "$LOG" ] && break; sleep 2; done
[ -f "$LOG" ] || { echo "WATCH: no $LOG"; exit 1; }
echo "watching $LOG"
seen=0; last_change=$(date +%s); n=0
for h in amy rose; do timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > $S/dmesgL0_$h 2>/dev/null; done
while true; do
    for h in amy rose; do ping -c1 -W3 $h.dos.cit.tum.de > /dev/null 2>&1 || echo "HOST DOWN: $h $(date -u +%T)"; done
    l=$(wc -l < "$LOG")
    if [ "$l" -gt "$seen" ]; then
        tail -n +$((seen + 1)) "$LOG" | head -n $((l - seen)) | \
            grep -aE '^===|^-- |^   |PASS|FAIL|ABORT|DONE|rror|terminate|core|Killed|timed out|CHECK' | cut -c1-220
        seen=$l; last_change=$(date +%s)
    fi
    now=$(date +%s)
    [ $((now - last_change)) -ge $STALL ] && { echo "STALL: no log growth for $((now - last_change)) s $(date -u +%T)"; last_change=$now; }
    grep -qE "$END" "$LOG" && { echo "WATCH END $(date -u +%T)"; exit 0; }
    n=$((n + 1))
    if [ $((n % 4)) = 0 ]; then
        for h in amy rose; do
            s0=$(cat $S/dmesgL0_$h 2>/dev/null || echo 0)
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | tail -n +$((s0 + 1)) | grep -E 'BUG|Oops|panic|hung_task|blocked for more|IO_PAGE_FAULT|Call Trace|segfault|refused'" 2>/dev/null | head -5 | sed "s/^/[dmesg $h] /"
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > $S/dmesgL0_$h 2>/dev/null
        done
    fi
    sleep 15
done
