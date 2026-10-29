#!/usr/bin/env bash
# 16 KiB host-started puts, new vs old V80 image: regress step 6 on each,
# ce_remote now prints BUSY reads per copy; the new image goes back at the end.
C=/scratch/harshanavkis/loom-proj/Coyote; B=/home/harshanavkis/coyote-bitstreams; R=/home/harshanavkis/loom-experiments/regress
BIT=$B/loom-switch-coalesce-clean/hw/bitstreams/cyt_top.bit
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
STEPS=6 $C/examples/loom_switch/regress.sh $R/20261007_busy_new
STEPS=6 $C/examples/loom_switch/regress.sh $R/20261007_busy_old --setup $BIT $B/loom-ce-get/cyt_top.pdi
$C/scripts/fpga/setup_loom_hosts.sh $BIT $B/loom-ce-prog2/cyt_top.pdi amy rose 2>&1 | grep -E '^SETUP|FAILED'
echo "AB: done"
