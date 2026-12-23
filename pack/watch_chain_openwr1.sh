#!/usr/bin/env bash
# Events of the test chain (tmux openwr_chain): its OPENWR lines, test_image.sh's steps and problems, silence > 20 min while a test runs. Remembers what it printed.
P=~/loom-experiments/pack; S=$P/watch_chain_openwr1.state; touch $S
say() { grep -qxF -- "$1" $S && return; echo "$1" >> $S; echo "$(date +%H:%M) $1"; }
while :; do
  while read -r l; do [ -n "$l" ] && say "chain: ${l:0:220}"; done < <(grep -a '^OPENWR' $P/chain_openwr1.out)
  L=$P/test_image_openwr1.log
  if [ -f $L ]; then
    while read -r l; do [ -n "$l" ] && say "test: ${l:0:220}"; done < <(grep -aE '^== |^(build_sw|setup|regress|pack|ra|ptdma|order|irq|vm)[_ ]|FAIL|ABORT|CHECK|ERROR|WRONG|wrong|timeout|TEST DONE' $L | head -80)
    grep -q '^OPENWR END' $P/chain_openwr1.out || { a=$(( ($(date +%s) - $(stat -c %Y $L)) / 60 )); [ $a -ge 20 ] && say "test: log silent for 20 min since $(date -r $L +%H:%M)"; }
  fi
  tmux has-session -t =openwr_chain 2>/dev/null || { say "chain session ended"; exit 0; }
  sleep 30
done
