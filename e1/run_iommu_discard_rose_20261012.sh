#!/usr/bin/env bash
# 2026-10-12: V80 -> U280 peer-to-peer writes ALONE (ce_local --discard: loom_ingress accepts and drops every write,
# nothing lands) on rose, IOMMU translated (DMA-FQ) vs identity, 3 s x 2 runs each, 16 MiB copies; then back.
set -u
STAGE=$(ls -td /home/harshanavkis/.cache/loom-setup/*/ | head -1); STAGE=${STAGE%/}
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
H=/home/harshanavkis/loom-experiments/e1/iommu_mode.sh
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_iommu_discard_rose; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "$1"; }
runset() { for i in 1 2; do on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" > $OUT/$1_$i.log 2>&1; echo "-- $1 run $i: $(grep -h '^discard:' $OUT/$1_$i.log)"; done; }
runset translated
on "bash $H identity $STAGE 0a000003 000A350E24E6 0000:c1:00.0" > $OUT/mode_identity.log 2>&1; grep -h 'IOMMU MODE' $OUT/mode_identity.log
grep -q 'IOMMU MODE OK' $OUT/mode_identity.log && runset identity
on "bash $H DMA-FQ $STAGE 0a000003 000A350E24E6 0000:c1:00.0" > $OUT/mode_back.log 2>&1; grep -h 'IOMMU MODE' $OUT/mode_back.log
runset translated_again
echo "iommu_discard_rose: done $(date -Is) $OUT"
