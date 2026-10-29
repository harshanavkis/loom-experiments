#!/usr/bin/env bash
# 2026-10-12: full regression of loom-ce-uwinra (Coyote 700750ac, md5 dc57636b) before it becomes the standard
# V80 image (images.sh V80_LOOM). regress.sh --setup would program both V80s; rose's V80 has no JTAG cable, so:
# amy's V80 <- uwinra (JTAG), rose's V80 driver only ('-', keeps its older image: steps with rose's V80 as the
# sender test that image), both U280s on the standard Loom image. Then regress.sh (all steps) against the current
# standard's regression (20261007_loom-ce-rd64), then ce_prog on both hosts (as test_build.sh).
#   tmux: bash ~/loom-experiments/regress/run_20261012_uwinra_regress.sh > ~/loom-experiments/regress/run_20261012_uwinra_regress.log 2>&1
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
PDI=/home/harshanavkis/coyote-bitstreams/loom-ce-uwinra/cyt_top.pdi
BASE=/home/harshanavkis/loom-experiments/regress/20261007_loom-ce-rd64/metrics.tsv
OUT=/home/harshanavkis/loom-experiments/regress/20261012_loom-ce-uwinra; mkdir -p $OUT
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
pick_agent() {
    for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
        SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done
    echo "no live ssh agent"; return 1
}
pick_agent || exit 1
md5sum $PDI $U280_LOOM | tee $OUT/images.md5
echo "== $(date +%T) setup: amy U280 Loom + V80 uwinra; rose U280 Loom + V80 driver only"
for try in 1 2; do
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM $PDI amy > $OUT/setup_amy.log 2>&1
    $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - rose > $OUT/setup_rose.log 2>&1
    [ "$(cat $OUT/setup_amy.log $OUT/setup_rose.log | grep -c '^SETUP OK')" = 2 ] && break
done
grep -hE '^SETUP|FAILED|not starting' $OUT/setup_amy.log $OUT/setup_rose.log
[ "$(cat $OUT/setup_amy.log $OUT/setup_rose.log | grep -c '^SETUP OK')" = 2 ] || { echo "SETUP FAILED"; exit 1; }
pick_agent
COMPARE=$BASE $C/examples/loom_switch/regress.sh $OUT
echo "REGRESS: regress.sh exit $?"
pick_agent
for h in amy rose; do
    echo "=== ce_prog on $h ($(date -u +%H:%M:%S))"
    ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "cd $C/examples/loom_ce/sw/build && sudo timeout 300 $NUMA ./ce_prog" 2>&1 | tee $OUT/ce_prog_$h.log
done
echo "REGRESS: done $(date -Is), results in $OUT"
