#!/usr/bin/env bash
# Events of one HACC run: watch_run.sh <OUT> <tmux session>; remembers what it printed (in OUT/.watch)
O=$1; S=$O/.watch; touch $S; p() { grep -qxF -- "$1" $S || { echo "$1" >> $S; echo "${1:0:330}"; }; }
while :; do
  while IFS= read -r l; do [ -n "$l" ] && p "$l"; done < <(grep -aE '^== |NOT STARTED|FAILED|^NUMA |^RCCL PACK|^MOE|^WRAP|^UC |^RDMA |RBEST|GPU RDMA (moe|bi) (PASS|FAIL)|^SOAK|SERVER|LINK|link checked|UP_DONE|Oops/BUG [1-9]|STOP|PACK NOT|Invalid module' $O/start.log 2>/dev/null)
  tmux has-session -t "=$2" 2>/dev/null || { p "HACC run ended"; exit 0; }
  [ -f $O/start.log ] && { a=$(( ($(date +%s) - $(stat -c %Y $O/start.log)) / 60 )); [ $a -ge 12 ] && p "silent for 12 min since $(date -r $O/start.log +%H:%M)"; }
  sleep 10
done
