#!/usr/bin/env bash
# Full regression of loom-switch-ot32 (U280) + loom-ce-uwinra (V80) on amy and rose, cards already up (SETUP OK
# amy 12:22:47, rose 13:46:36; no re-setup: rose's V80 JTAG failed twice today). = test_build.sh after its setup.
set -u
REPO=/scratch/harshanavkis/loom-proj/Coyote
BASE=/home/harshanavkis/loom-experiments/regress/20261012_loom-ce-uwinra/metrics.tsv
OUT=/home/harshanavkis/loom-experiments/regress/20261013_loom-switch-ot32
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
pick_agent() {
    for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
        SSH_AUTH_SOCK=$s timeout 5 ssh-add -l > /dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done
    echo "TEST: no live ssh agent"; return 1; }
pick_agent || exit 1
COMPARE=$BASE "$REPO/examples/loom_switch/regress.sh" "$OUT"
echo "TEST: regress.sh exit $?"
pick_agent
for h in amy rose; do
    echo "=== ce_prog on $h ($(date -u +%H:%M:%S))"
    ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "cd $REPO/examples/loom_ce/sw/build && sudo timeout 300 $NUMA ./ce_prog" 2>&1 | tee "$OUT/ce_prog_$h.log"
done
echo "TEST: done $(date -Is), results in $OUT"
