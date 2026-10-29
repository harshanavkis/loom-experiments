#!/usr/bin/env bash
# steer_cores.sh on|off (run on a testbed host; 2026-10-28, owner: "testing has priority over other users' jobs"): keeps
# other users' processes off the benchmark cores 32-35 while a measurement runs. "on" sets every process of another
# non-system user (uid 1000-59999) whose affinity is not yet recorded to the online CPUs minus 32-35 (all threads) and records
# its original affinity in /tmp/steer_cores.<host>.txt; repeated "on" calls catch new processes. "off" restores the recorded
# affinities and removes the file. Priorities are not touched; processes keep running.
set -u
F=/tmp/steer_cores.$(hostname).txt
ME=$(id -u harshanavkis)
mask() {   # online CPUs without 32-35, as a taskset list
    awk -v RS=, '{n = split($0, r, "-"); a = r[1] + 0; b = (n > 1 ? r[2] : r[1]) + 0
        for (c = a; c <= b; c++) if (c < 32 || c > 35) printf "%s%d", (k++ ? "," : ""), c}' /sys/devices/system/cpu/online
}
case ${1:-} in
on)
    M=$(mask); touch $F; n=0
    for p in $(ps -eo pid=,uid= | awk -v me=$ME '$2 >= 1000 && $2 < 60000 && $2 != me {print $1}'); do
        grep -q "^$p " $F && continue
        o=$(taskset -pc $p 2>/dev/null | sed 's/.*: //'); [ -n "$o" ] || continue
        sudo taskset -a -pc $M $p > /dev/null 2>&1 && { echo "$p $o" >> $F; n=$((n + 1)); }
    done
    echo "steer on $(hostname): $n new, $(wc -l < $F) recorded";;
off)
    n=0
    [ -f $F ] && while read -r p o; do sudo taskset -a -pc $o $p > /dev/null 2>&1 && n=$((n + 1)); done < $F
    rm -f $F; echo "steer off $(hostname): $n restored";;
*) echo "usage: steer_cores.sh on|off"; exit 1;;
esac
