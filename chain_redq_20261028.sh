#!/usr/bin/env bash
# 2026-10-28 evening: after the 3-rank Loom window-32 run (tmux l3w32) prints LSTEP DONE, rerun Loom's 2-rank rs + ar_ring
# (run_redloom_20261028.sh, as e5_ptdma/20261028_1756_redloom) on hosts free of manos's jobs (stopped 20:44, owner OK): the
# 17:37 / 17:56 sessions ran with his ~40 jobs on amy (amy's reductions 1.6-3.7x slower). Stops if the first run failed.
#   tmux new-session -d -s redq "bash /home/harshanavkis/loom-experiments/chain_redq_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_redq_20261028.log"
set -u
X=/home/harshanavkis/loom-experiments; L=$X/chain_l3w32_20261028.log
echo "REDQ waiting for l3w32 $(date -Is)"
until grep -q "CHAIN END" $L; do sleep 60; done
grep -q "LSTEP DONE" $L || { echo "REDQ STOP: l3w32 did not print LSTEP DONE"; exit 1; }
grep -qE "LSTEP FAILED" $L && { echo "REDQ STOP: l3w32 failed"; exit 1; }
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
for h in amy rose clara; do echo "REDQ $h: $(timeout 20 ssh -n $h.dos.cit.tum.de 'echo manos busy $(ps -u manos -o pcpu= | awk "\$1>50" | wc -l), load $(cut -d" " -f1 /proc/loadavg)')"; done
echo "REDQ start redloom $(date -Is)"
bash $X/e5_ptdma/run_redloom_20261028.sh
echo "REDQ END $(date -Is)"
