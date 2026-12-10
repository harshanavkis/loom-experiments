#!/usr/bin/env bash
# Watch a test_image.sh run: watch_test.sh <image dir name suffix> [stall s]
# Hosts up (ping every 15 s), summary.txt lines as they come, run.log failure signatures, amy/rose kernel errors
# every 60 s, stall (no growth of run.log for STALL s), end (TEST DONE).
mkdir -p /tmp/hvub-watch; SUF=$1; STALL=${2:-600}; T0=$(date +%s); S=/tmp/hvub-watch
D=""; for i in $(seq 1 60); do
    D=$(ls -td $HOME/loom-experiments/test_image/*_$SUF 2>/dev/null | head -1)
    [ -n "$D" ] && [ $(stat -c %Y "$D") -ge $((T0 - 300)) ] && break; D=""; sleep 5; done
[ -n "$D" ] || { echo "WATCH: no new test_image dir *_$SUF"; exit 1; }
echo "watching $D"
for h in amy rose; do timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > $S/tdm0_$h 2>/dev/null; done
ss=0; sr=0; last=$(date +%s); n=0
while true; do
    for h in amy rose; do ping -c1 -W3 $h.dos.cit.tum.de > /dev/null 2>&1 || echo "HOST DOWN: $h $(date -u +%T)"; done
    if [ -f $D/summary.txt ]; then
        l=$(wc -l < $D/summary.txt)
        [ "$l" -gt "$ss" ] && { tail -n +$((ss + 1)) $D/summary.txt | head -n $((l - ss)) | cut -c1-200; ss=$l; }
    fi
    if [ -f $D/run.log ]; then
        l=$(wc -l < $D/run.log)
        if [ "$l" -gt "$sr" ]; then
            tail -n +$((sr + 1)) $D/run.log | head -n $((l - sr)) | grep -aE "Kernel panic|BUG:|Oops|timed out|FAILED|ABORT" | cut -c1-200
            sr=$l; last=$(date +%s)
        fi
    fi
    [ $(( $(date +%s) - last )) -ge $STALL ] && { echo "STALL: run.log unchanged for $STALL s $(date -u +%T)"; last=$(date +%s); }
    grep -q "TEST DONE" $D/summary.txt 2>/dev/null && { echo "WATCH END $(date -u +%T)"; exit 0; }
    n=$((n + 1))
    if [ $((n % 4)) = 0 ]; then
        for h in amy rose; do
            s0=$(cat $S/tdm0_$h 2>/dev/null || echo 0)
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | tail -n +$((s0 + 1)) | grep -E 'BUG|Oops|panic|hung_task|blocked for more|Call Trace|refused|MMU handler error'" 2>/dev/null | head -5 | sed "s/^/[dmesg $h] /"
            timeout 20 ssh -o ConnectTimeout=10 -n $h.dos.cit.tum.de "sudo dmesg | wc -l" > $S/tdm0_$h 2>/dev/null
        done
    fi
    sleep 15
done
