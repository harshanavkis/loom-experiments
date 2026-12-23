#!/usr/bin/env bash
# All events of the night 2026-12-22/23 in one Monitor: both builds (+ the U55C's opt2), the U280 test chain, the checks after it. Each part remembers what it printed.
trap 'kill $(jobs -p) 2>/dev/null' EXIT
P=~/loom-experiments/pack; S=$P/watch_night.state; touch $S
bash /scratch/harshanavkis/loom-proj/watch_u280fast.sh & bash /scratch/harshanavkis/loom-proj/watch_fastwr1.sh & bash $P/watch_chain_fastwr1.sh &
while :; do
  while read -r l; do [ -n "$l" ] && ! grep -qxF -- "$l" $S && { echo "$l" >> $S; echo "${l:0:230}"; }; done < <(grep -a '^AFTER' $P/after_fastwr1.out)
  tmux has-session -t =fastwr_after 2>/dev/null || { l="AFTER session ended"; grep -qxF "$l" $S || { echo "$l" >> $S; echo "$l"; }; }
  sleep 30
done
