#!/usr/bin/env bash
# 2026-10-15: standard images (U280 loom-switch-qdma64, V80 sc32) with both drivers rebuilt at d5741c7b (V80 driver 28e7e405: shared pci_qdma.c changes since 10-06).
# so the CPU's write-combining window mapping is not downgraded). Full regression vs the sc32 baseline, then ce_prog.
REPO=/scratch/harshanavkis/loom-proj/Coyote
U280_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-qdma64/hw/bitstreams/cyt_top.bit
V80_IMG=/home/harshanavkis/coyote-bitstreams/loom-ce-sc32/cyt_top.pdi
BASE=/home/harshanavkis/loom-experiments/regress/20261013_loom-ce-sc32/metrics.tsv
OUT=/home/harshanavkis/loom-experiments/regress/20261015_std-qdma64-v80drv
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
COMPARE=$BASE "$REPO/examples/loom_switch/regress.sh" "$OUT" --setup "$U280_IMG" "$V80_IMG"
echo "RUN: regress.sh exit $?"
for h in amy rose; do
    echo "=== ce_prog on $h ($(date -u +%H:%M:%S))"
    ssh -o ConnectTimeout=15 -n $h.dos.cit.tum.de \
        "cd $REPO/examples/loom_ce/sw/build && sudo timeout 300 $NUMA ./ce_prog" 2>&1 | tee "$OUT/ce_prog_$h.log" | tail -3
done
echo "RUN: done $(date -Is), results in $OUT"
