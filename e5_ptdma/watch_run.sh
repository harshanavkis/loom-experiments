#!/usr/bin/env bash
# Watch a run's log (bash, not zsh: word splitting): prints the log lines matching $3, a STALL after $4 s without a new
# line, any reboot / unreachable amy or rose (uptime drops), and RUN ENDED when the end marker $2 appears or tmux $5 is gone.
#   bash watch_run.sh <log> <end regex> <line regex> <stall s> <tmux session>
L=$1; END=$2; RX=$3; STALL=${4:-300}; TS=$5
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
until [ -f "$L" ]; do sleep 1; done
tail -n +1 -f "$L" | grep -E --line-buffered "$RX" &
declare -A up0 miss
for h in amy rose; do up0[$h]=$(timeout 10 ssh -o ConnectTimeout=6 -n $h.dos.cit.tum.de 'cut -d. -f1 /proc/uptime' 2>/dev/null); done
while true; do
    sleep 30
    now=$(date +%s); m=$(stat -c %Y "$L")
    [ $((now - m)) -gt "$STALL" ] && echo "STALL: no log line for $((now - m)) s"
    for h in amy rose; do
        u=$(timeout 10 ssh -o ConnectTimeout=6 -n $h.dos.cit.tum.de 'cut -d. -f1 /proc/uptime' 2>/dev/null)
        if [ -z "$u" ]; then miss[$h]=$(( ${miss[$h]:-0} + 1 )); [ ${miss[$h]} -ge 2 ] && echo "HOST $h NOT REACHABLE (${miss[$h]} checks)"
        elif [ -n "${up0[$h]}" ] && [ "$u" -lt "${up0[$h]}" ]; then echo "HOST $h REBOOTED (uptime $u s)"; up0[$h]=$u
        else up0[$h]=$u; miss[$h]=0; fi
    done
    grep -qE "$END" "$L" && { sleep 20; echo "RUN ENDED: $(grep -E "$END" "$L" | tail -1)"; exit 0; }
    tmux has-session -t "$TS" 2>/dev/null || { echo "tmux $TS gone: $(tail -2 "$L" | tr '\n' ' ')"; exit 1; }
done
