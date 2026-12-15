#!/usr/bin/env bash
# Read-only follow-up to survey_hacc.sh for servers without password-free sudo: same facts from world-readable files.
s() { echo; echo "== $*"; }
s "IOMMU"; echo "groups: $(ls /sys/kernel/iommu_groups | wc -l), class/iommu: $(ls /sys/class/iommu 2>/dev/null | wc -l)"; ls /sys/firmware/acpi/tables | grep -E 'IVRS|DMAR'
grep -E '^CONFIG_(AMD_IOMMU|VFIO|VFIO_PCI|HUGETLBFS|PCI_P2PDMA|AMD_PTDMA|IOMMU_DEFAULT[A-Z_]*|PCI_REALLOC[A-Z_]*|IO_STRICT_DEVMEM)=' /boot/config-$(uname -r)
s "BARs (FPGA, GPU): size @ address"
for d in $(lspci -D -d 10ee: | awk '{print $1}') $(lspci -D -d 1002: | grep -iE 'display|3d' | awk '{print $1}'); do
    echo "$d class $(cat /sys/bus/pci/devices/$d/class)"; n=0
    while read a b f; do [ $((b)) -gt 0 ] && printf "    BAR%d %d MiB @ %s\n" $n $(( (b - a + 1) >> 20 )) $a; n=$((n+1)); done < <(head -6 /sys/bus/pci/devices/$d/resource)
done
s "bridge prefetchable windows >= 1 GiB"
for p in /sys/bus/pci/devices/*; do [ "$(cut -c1-6 $p/class)" = 0x0604 ] || continue
    while read a b f; do sz=$(( (b - a + 1) >> 30 )); [ $((b)) -gt 0 ] && [ $sz -ge 1 ] && echo "$(basename $p) $a-$b $sz GiB"; done < $p/resource; done
s "physical address bits"; grep -m1 'address sizes' /proc/cpuinfo
s "groups / devices"; id; ls -l /dev/kvm /dev/vfio 2>&1; ls -l /dev/bus/usb/001/00[3-6] /dev/ttyUSB* 2>&1 | head -20
s "Vivado / XRT / ROCm / QEMU"; ls -d /tools/Xilinx/* /tools/Xilinx/*/* /opt/xilinx/* /opt/rocm* /opt/hdev* 2>/dev/null | head -50; ls /usr/bin/qemu-system* 2>&1 | head -3
s "hdev"; timeout 10 hdev --help 2>&1 | head -60
s "sudoers hints"; ls -ld /etc/sudoers.d 2>&1
s "other users"; who | awk '{print $1}' | sort | uniq -c
s "data net"; ip -br -4 addr; ip route | head
echo; echo "SURVEY DONE"
