#!/usr/bin/env bash
# 2026-10-28 evening (owner: "schedule it, otherwise it is unfair to loom"): Loom at THREE ranks with its ACK window at 32
# (was 16 in the 10-25 three-rank data, where the switch's one 16-packet window per card cost Loom's 64 KiB all-gather 3%;
# RDMA keeps 16 per connection = 32 per card at three ranks). Image loom-switch-icrc, same script / binary / flags as the
# two-rank 10-28 run (e5_ptdma/20261028_1737_lstep): run_lstep_w32_20261028.sh PARTS="verify3 loom3" LOPT="--window 32"
# (verify at 4 KiB / 64 KiB / 1 MiB first, then every collective x size ascending; nstats after every point). manos's
# sweep jobs on amy and clara were stopped first (owner: "you can kill manos' jobs, he told me its ok"); no core steering.
# RDMA is not rerun (window 32 freezes at three ranks).
#   tmux new-session -d -s l3w32 "bash /home/harshanavkis/loom-experiments/chain_l3w32_20261028.sh 2>&1 | tee /home/harshanavkis/loom-experiments/chain_l3w32_20261028.log"
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
HOSTS="amy rose clara"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
trap 'echo "CHAIN END $(date -Is)"' EXIT
echo "CHAIN start $(date -Is)"
LOOM_IMG=$B/loom-switch-icrc/hw/bitstreams/cyt_top.bit PARTS="verify3 loom3" LOPT="--window 32" \
    bash $X/e5_ptdma/run_lstep_w32_20261028.sh
echo "CHAIN lstep exit $? $(date -Is)"
