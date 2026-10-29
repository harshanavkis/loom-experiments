#!/usr/bin/env bash
# 2026-10-12: does the IOMMU's translation of peer-to-peer writes cap V80 -> U280 at ~10.6 GB/s? On rose (standard
# images, cards not reprogrammed): ce_local 16 MiB x 7 for V80 -> U280 -> host (Loom's push path, no network),
# V80 self-loop, V80 -> U280 -> V80 HBM, and V80 -> host (no P2P, control) with rose's U280 + V80 IOMMU groups
# translated (DMA-FQ, as now), then identity (no translation), then DMA-FQ again (back to normal + repeat).
#   bash ~/loom-experiments/e1/run_iommu_p2p_rose_20261012.sh   (on clara, in tmux) -> e1/<time>_iommu_p2p_rose/
set -u
STAGE=$(ls -td /home/harshanavkis/.cache/loom-setup/*/ | head -1); STAGE=${STAGE%/}
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
H=/home/harshanavkis/loom-experiments/e1/iommu_mode.sh
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_iommu_p2p_rose; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "$1"; }
groups() { on 'for d in 0000:e1:00.0 0000:c1:00.0; do g=$(basename $(readlink -f /sys/bus/pci/devices/$d/iommu_group)); printf "%s=%s " $d $(cat /sys/kernel/iommu_groups/$g/type); done'; }
runset() {   # runset <label>
    echo "== $(date +%T) $1: IOMMU $(groups)"
    for m in "" --self --land-v80 --host; do
        L=$OUT/${1}_ce_local${m:-_u280host}.log
        on "cd $CE && sudo stdbuf -oL timeout 240 $NUMA ./ce_local $m 16777216 7" > $L 2>&1
        rates=$(sed -nE 's/^(ok|FAIL).*fence (seen )?after [0-9.]+ us \(([0-9.]+) GB\/s\).*/\3/p' $L | tr '\n' ' ')
        echo "-- $1 ce_local ${m:-(V80 -> U280 -> host)}: $rates$(grep -oE '\b(PASS|FAIL)\b' $L | tail -1)"
    done
}
echo "stage $STAGE"
runset translated
echo "== $(date +%T) switching to identity"
on "bash $H identity $STAGE 0a000003 000A350E24E6 0000:c1:00.0" 2>&1 | tee $OUT/mode_identity.log | grep -E 'group|IOMMU MODE'
grep -q 'IOMMU MODE OK' $OUT/mode_identity.log || { echo "SWITCH FAILED (identity), trying to go back"; on "bash $H DMA-FQ $STAGE 0a000003 000A350E24E6 0000:c1:00.0" 2>&1 | tail -3; exit 1; }
runset identity
echo "== $(date +%T) switching back to DMA-FQ"
on "bash $H DMA-FQ $STAGE 0a000003 000A350E24E6 0000:c1:00.0" 2>&1 | tee $OUT/mode_back.log | grep -E 'group|IOMMU MODE'
grep -q 'IOMMU MODE OK' $OUT/mode_back.log || { echo "SWITCH BACK FAILED - rose needs setup_loom_hosts.sh"; exit 1; }
runset translated_again
echo "iommu_p2p_rose: done $(date -Is) $OUT"
