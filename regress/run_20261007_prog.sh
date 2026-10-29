#!/usr/bin/env bash
# The V80 program-mode image (build_oct07_prog, 848a3dc7): wait for the build
# and stage it, the full regression against 20261006_driver_tlbfix, then
# ce_prog (program-mode self-test + rates) on amy and rose. Run in tmux on clara.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote
OUT=/home/harshanavkis/loom-experiments/regress/20261007_prog
BIT=/home/harshanavkis/coyote-bitstreams/loom-switch-coalesce-clean/hw/bitstreams/cyt_top.bit
PDI=/home/harshanavkis/coyote-bitstreams/loom-ce-prog/cyt_top.pdi
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"

# ssh to the hosts needs a forwarded agent (VS Code's, or an ssh -A login's);
# a VS Code reconnect replaces its socket, so take whichever one is alive
# now, and wait (up to 12 h) while none is
pick_agent() {
    for i in $(seq 1 720); do
        for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
            if SSH_AUTH_SOCK=$s timeout 5 ssh-add -l > /dev/null 2>&1; then export SSH_AUTH_SOCK=$s; echo "RUNNER: agent $s"; return 0; fi
        done
        [ $i = 1 ] && echo "RUNNER: no live ssh agent; waiting for one (reconnect VS Code or log in with ssh -A)"
        sleep 60
    done
    return 1
}

$C/scripts/fpga/wait_build.sh ce build_oct07_prog loom-ce-prog || { echo "RUNNER: no image, stopping"; exit 1; }
[ -f "$PDI" ] || { echo "RUNNER: $PDI missing, stopping"; exit 1; }
pick_agent || { echo "RUNNER: no ssh agent, stopping"; exit 1; }

COMPARE=/home/harshanavkis/loom-experiments/regress/20261006_driver_tlbfix/metrics.tsv \
    $C/examples/loom_switch/regress.sh $OUT --setup $BIT $PDI
echo "RUNNER: regress.sh exit $?"

pick_agent
for h in amy rose; do
    echo "=== ce_prog on $h ($(date -u +%H:%M:%S))"
    ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "cd $C/examples/loom_ce/sw/build && sudo timeout 300 $NUMA ./ce_prog" 2>&1 | tee $OUT/ce_prog_$h.log
done
echo "RUNNER: done $(date -Is)"
