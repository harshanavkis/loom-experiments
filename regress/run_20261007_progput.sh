#!/usr/bin/env bash
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
STEPS=7 /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/regress.sh /home/harshanavkis/loom-experiments/regress/20261007_progput
