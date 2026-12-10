#!/usr/bin/env bash
# C7 on bare metal, no Loom: the guest's dmatest natively on rose's PTDMA 0000:e9:00.2, with rose's stock ptdma or,
# with PTDMA_KO, a patched module (examples/loom_switch/jigsaw/vm/mk_ptdma_fix.sh) loaded in its place for the test;
# the stock module is loaded again at the end (also on interrupt). The function stays on ptdma (no vfio-pci, so no
# reset; README: an FLR breaks PTDMA's DMA). Fresh insmod/rmmod of dmatest per run, as in the guest.
# WARNING: with the STOCK driver, 8 threads crashed rose in the second run (2026-12-09).
#   env: PTDMA_KO (patched module on clara, copied to rose), BDF,
#        PHASES ';'-separated "label runs threads size iters extra" (extra: more dmatest params, '-' for none);
#        default the C7 VM parameters: "irq8_1m 11 8 1048576 1000 -"
# No hosthog (owner 2026-12-09: no claims for development runs).
set -u
BDF=${BDF:-0000:e9:00.2}; KO=${PTDMA_KO:-}; PHASES=${PHASES:-irq8_1m 11 8 1048576 1000 -}
OUT=/home/harshanavkis/loom-experiments/jigsaw/$(date -u +%Y%m%d_%H%M%S)_c7_native_rose$([ -n "$KO" ] && echo _fix); mkdir -p $OUT
exec > >(tee $OUT/run.log) 2>&1
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
r() { timeout ${T:-120} ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "$1"; }
D=/sys/bus/pci/devices/$BDF
# module identity = GNU build ID (NixOS modules have no srcversion); the stock module is the nix store one (same md5 as
# rose's, 65293a3b)
STOCK_KO=/nix/store/a0bh0c3y9i92hcjrc7c6k8vh6wcf52vm-linux-6.18.63-modules/lib/modules/6.18.63/kernel/drivers/dma/amd/ptdma/ptdma.ko.xz
bid() { readelf -n "$1" | awk '/Build ID/{print $3}'; }
loaded_id() { r "sudo od -An -tx1 -v /sys/module/ptdma/notes/.note.gnu.build-id 2>/dev/null | tr -d ' \n'" | tail -c 40; }
xz -dc $STOCK_KO > $OUT/stock_ptdma.ko; STOCK_ID=$(bid $OUT/stock_ptdma.ko); rm -f $OUT/stock_ptdma.ko
[ ${#STOCK_ID} = 40 ] || { echo "C7 NATIVE FAILED: no stock build ID"; exit 1; }
restore() {
    r "lsmod | grep -q '^dmatest ' && sudo rmmod dmatest"
    if [ "$(loaded_id)" != "$STOCK_ID" ]; then
        r "sudo rmmod ptdma 2>/dev/null; sudo modprobe ptdma && sleep 1"
    fi
    echo "restored: ptdma build ID $(loaded_id) (stock $STOCK_ID), $BDF -> $(r "basename \$(readlink $D/driver)")"
}
trap restore EXIT

r "lsmod | grep -q '^dmatest '" && { echo "C7 NATIVE FAILED: dmatest already loaded on rose"; exit 1; }
r "pgrep -x remote_ptdma" && { echo "C7 NATIVE FAILED: a VM run is active on rose"; exit 1; }
[ "$(loaded_id)" = "$STOCK_ID" ] || { echo "C7 NATIVE FAILED: rose's ptdma is not the stock module"; exit 1; }
if [ -n "$KO" ]; then
    r "mkdir -p $(dirname $KO)" && rsync -a $KO rose.dos.cit.tum.de:$KO || { echo "C7 NATIVE FAILED: rsync"; exit 1; }
    WANT=$(bid $KO)
    r "sudo rmmod ptdma && sudo insmod $KO && sleep 1"
    [ ${#WANT} = 40 ] && [ "$(loaded_id)" = "$WANT" ] || { echo "C7 NATIVE FAILED: patched ptdma not loaded"; exit 1; }
    echo "ptdma: patched $KO (md5 $(md5sum < $KO | cut -c1-8), build ID $WANT) in place of stock ($STOCK_ID)"
fi
CH=$(r "for c in /sys/class/dma/*; do [ \"\$(basename \$(readlink -f \$c/device))\" = $BDF ] && basename \$c; done")
DRV=$(r "basename \$(readlink $D/driver)")
echo "rose $BDF: driver $DRV (build ID $(loaded_id), taint [$(r 'cat /sys/module/ptdma/taint')]), channel $CH, reset_method [$(r "cat $D/reset_method")], iommu domain $(r "cat $D/iommu_group/type")" | tee $OUT/setup.txt
[ "$DRV" = ptdma ] && [ -n "$CH" ] || { echo "C7 NATIVE FAILED: $BDF not on ptdma / no channel"; exit 1; }

IFS=';' read -ra PH <<< "$PHASES"
for ph in "${PH[@]}"; do
    read -r label runs threads size iters extra <<< "$ph"; [ "$extra" = - ] && extra=
    TOT=0; FAIL=0; BAD=0
    for i in $(seq 1 $runs); do
        r "sudo dmesg | tail -1" > $OUT/mark_${label}_$i.txt
        T=900 r "sudo modprobe dmatest timeout=5000 iterations=$iters test_buf_size=$size threads_per_chan=$threads max_channels=1 $extra \
            && echo $CH | sudo tee /sys/module/dmatest/parameters/channel > /dev/null && echo 1 | sudo tee /sys/module/dmatest/parameters/run > /dev/null \
            && n=0; while [ \"\$(cat /sys/module/dmatest/parameters/run)\" = Y ] && [ \$n -lt 600 ]; do sleep 1; n=\$((n + 1)); done; \
            sudo dmesg | sed -n '/$(sed 's/[][\/.*^$]/\\&/g' $OUT/mark_${label}_$i.txt)/,\$p' | tail -n +2; sudo rmmod dmatest" > $OUT/dmesg_${label}_$i.txt 2>&1
        F=$OUT/dmesg_${label}_$i.txt
        S=$(grep -oE 'copy[0-9]+: summary [0-9]+ tests, [0-9]+ failures' $F | sort -u)
        t=$(echo "$S" | awk '{s+=$3} END{print s+0}'); f=$(echo "$S" | awk '{s+=$5} END{print s+0}'); n=$(echo "$S" | grep -c summary)
        b=$(grep -ciE 'IO_PAGE_FAULT|PTDMA error|timed out|BUG|list_del|WARNING|Oops' $F)
        TOT=$((TOT + t)); FAIL=$((FAIL + f)); BAD=$((BAD + b))
        echo "$(date -u +%T) $label run $i: $n threads, $t copies, $f failures, $b fault/error/BUG lines; $(grep -oE 'summary.*' $F | head -1)"
    done
    echo "PHASE $label ($threads threads, $size B, $iters iterations${extra:+, $extra}): $TOT copies, $FAIL failures, $BAD fault/error/BUG lines"
done
echo "C7 NATIVE DONE ($OUT)"
