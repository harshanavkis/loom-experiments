#!/usr/bin/env bash
# Run ON amy or rose (sudo): switch the U280's and the V80's IOMMU group to MODE (identity = no translation, or the
# default DMA-FQ) without reprogramming either card: unload both Coyote drivers, set each group's type (a group can
# change only with no driver bound in it), reload the drivers from STAGE (as setup_loom_hosts.sh loads them).
#   iommu_mode.sh <identity|DMA-FQ> <setup stage dir> <u280 ip hex> <u280 mac> <v80 bdf>
set -u
MODE=$1 STAGE=$2 IP=$3 MAC=$4 V80=$5 U280=0000:e1:00.0
fail() { echo "IOMMU MODE FAILED on $(hostname): $*"; exit 1; }
for m in coyote_driver_versal coyote_driver; do
    lsmod | grep -q "^$m " && { sudo rmmod $m || fail "cannot unload $m"; }
done
for d in $U280 $V80; do
    g=$(basename "$(readlink -f /sys/bus/pci/devices/$d/iommu_group)")
    for x in /sys/kernel/iommu_groups/$g/devices/*; do
        [ -e "$x/driver" ] && fail "group $g: $(basename $x) still bound to $(basename "$(readlink -f $x/driver)")"
    done
    echo "$MODE" | sudo tee /sys/kernel/iommu_groups/$g/type >/dev/null || fail "group $g ($d): cannot set $MODE"
    echo "   $d group $g: $(cat /sys/kernel/iommu_groups/$g/type) ($(ls /sys/kernel/iommu_groups/$g/devices | tr '\n' ' '))"
done
sudo insmod $STAGE/coyote_driver.ko ip_addr=0x$IP mac_addr=$MAC || fail "U280 driver insmod"
for i in $(seq 1 20); do
    got=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_ip 2>/dev/null | grep -oE '[0-9a-f]{8}' | head -1)
    [ -n "$got" ] && break; sleep 1
done
[ "$got" = "$IP" ] || fail "U280 identity ${got:-none}, want $IP"
sudo insmod $STAGE/coyote_driver_versal.ko || fail "V80 driver insmod"
sleep 2
for d in $U280 $V80; do
    [ "$(cat /sys/bus/pci/devices/$d/current_link_width)" = 16 ] || fail "$d link x$(cat /sys/bus/pci/devices/$d/current_link_width)"
    [ -e /sys/bus/pci/devices/$d/driver ] || fail "$d has no driver"
done
echo "IOMMU MODE OK $(hostname): $MODE (U280 $got, both x16, drivers bound)"
