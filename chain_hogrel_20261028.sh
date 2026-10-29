#!/usr/bin/env bash
# 2026-10-28 evening (owner: "enable hosthog for clara, amy and rose while running these experiments"): claimed by hand at
# 20:46 (120 min, timeout 22:46); release on all three as soon as the queued rs/ar_ring rerun (tmux redq) ends or stops.
set -u
L=/home/harshanavkis/loom-experiments/chain_redq_20261028.log
until grep -qE "REDQ (END|STOP)" $L 2>/dev/null; do sleep 60; done
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
for h in amy rose clara; do echo "$h: $(timeout 60 ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de 'sudo hosthog release 2>&1 | tail -1')"; done
echo "HOGREL DONE $(date -Is)"
