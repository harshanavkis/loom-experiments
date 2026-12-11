#!/usr/bin/env bash
# Read-only survey of a HACC server for Loom (2026-12-11): what the Loom images, setup and the GPU guest need.
# Changes nothing (reads only; sudo for lspci -vv, /proc/iomem, dmesg). Run on a booked server:
#   bash survey_hacc.sh > survey_$(hostname -s).txt 2>&1
s() { echo; echo "== $*"; }
s "host"; hostname -f; date -u; uname -r; cat /etc/os-release 2>/dev/null | grep -E '^(PRETTY_NAME|VERSION_ID)='
s "kernel command line"; cat /proc/cmdline
s "CPU / NUMA"; lscpu | grep -E 'Model name|Socket|Core|Thread|NUMA node'; grep MemTotal /proc/meminfo
s "board / BIOS"; cat /sys/class/dmi/id/{board_vendor,board_name,bios_version,bios_date} 2>/dev/null | paste -sd' '
s "huge pages (per node: 2 MiB, 1 GiB nr/free)"
for n in /sys/devices/system/node/node*; do
    echo "$(basename $n): 2M $(cat $n/hugepages/hugepages-2048kB/nr_hugepages)/$(cat $n/hugepages/hugepages-2048kB/free_hugepages)" \
         "1G $(cat $n/hugepages/hugepages-1048576kB/nr_hugepages 2>/dev/null)/$(cat $n/hugepages/hugepages-1048576kB/free_hugepages 2>/dev/null)" \
         "MemFree $(grep MemFree $n/meminfo | awk '{print int($4/1048576)}') GiB"
done
mount | grep hugetlbfs
s "IOMMU"; sudo dmesg | grep -iE 'AMD-Vi|DMAR|iommu' | head -8; ls /sys/kernel/iommu_groups | wc -l
for g in $(ls /sys/kernel/iommu_groups | head -3); do echo "group $g type $(cat /sys/kernel/iommu_groups/$g/type 2>/dev/null)"; done
s "KVM / vfio / QEMU"; ls -l /dev/kvm 2>&1; lsmod | grep -E '^(kvm|kvm_amd|kvm_intel|vfio|vfio_pci|vfio_iommu_type1) ' ; modinfo -n vfio-pci 2>&1 | head -1
command -v qemu-system-x86_64 && qemu-system-x86_64 --version | head -1
s "Xilinx devices (FPGAs)"
for d in $(lspci -D -d 10ee: | awk '{print $1}'); do
    p=/sys/bus/pci/devices/$d
    echo "$d: $(lspci -s $d | cut -d' ' -f2-) | id $(cat $p/vendor):$(cat $p/device) | numa $(cat $p/numa_node) |" \
         "root $(readlink -f $p | cut -d/ -f4) | link $(cat $p/current_link_speed 2>/dev/null) x$(cat $p/current_link_width 2>/dev/null)" \
         "(max $(cat $p/max_link_speed 2>/dev/null) x$(cat $p/max_link_width 2>/dev/null)) | driver $(basename $(readlink -f $p/driver) 2>/dev/null) |" \
         "iommu group $(basename $(readlink -f $p/iommu_group) 2>/dev/null)"
    sudo lspci -s $d -vv | grep -E 'Region|Expansion ROM|Resizable|BAR [0-9]:' | sed 's/^/    /'
done
s "GPUs (AMD 1002, NVIDIA 10de)"
for d in $(lspci -D -d 1002: | grep -iE 'display|3d|processing' | awk '{print $1}') $(lspci -D -d 10de: | awk '{print $1}'); do
    p=/sys/bus/pci/devices/$d
    echo "$d: $(lspci -s $d | cut -d' ' -f2-) | id $(cat $p/vendor):$(cat $p/device) | numa $(cat $p/numa_node) |" \
         "root $(readlink -f $p | cut -d/ -f4) | link $(cat $p/current_link_speed 2>/dev/null) x$(cat $p/current_link_width 2>/dev/null) |" \
         "driver $(basename $(readlink -f $p/driver) 2>/dev/null) | iommu group $(basename $(readlink -f $p/iommu_group) 2>/dev/null)"
    sudo lspci -s $d -vv | grep -E 'Region|Resizable|BAR [0-9]:|AtomicOpsCap|AtomicOpsCtl|10BitTag' | sed 's/^/    /'
done
s "AMD DMA engines (PTDMA and similar: class 1080 / 0880 from vendor 1022)"
lspci -D -nn -d 1022: | grep -E '\[1080\]|\[0880\]' | head -20
s "root complexes: 64-bit MMIO windows >= 64 GiB"
sudo grep -E '^[0-9a-f]+-[0-9a-f]+ : PCI Bus 0000:' /proc/iomem | while read r _ _ _ bus; do
    a=0x${r%-*}; b=0x${r#*-}; sz=$(( (b - a + 1) >> 30 )); [ $sz -ge 64 ] && echo "$r ${sz} GiB bus $bus"; done
s "root complex of each bus with a device numa"; for b in $(ls /sys/devices | grep -E '^pci0000'); do echo "$b numa $(cat /sys/devices/$b/0000:${b#pci0000:}:00.0/numa_node 2>/dev/null)"; done
s "network interfaces"; ip -br link | grep -v '^lo'; for i in $(ls /sys/class/net | grep -v lo); do
    echo "$i mtu $(cat /sys/class/net/$i/mtu) speed $(cat /sys/class/net/$i/speed 2>/dev/null) driver $(basename $(readlink -f /sys/class/net/$i/device/driver) 2>/dev/null)"; done
command -v rdma >/dev/null && rdma link 2>/dev/null | head
s "JTAG (USB) and tools"; lsusb 2>/dev/null | grep -iE 'xilinx|future tech|0403:|03fd:'
for t in vivado vitis_hls xbutil ami_tool hdev xrt-smi; do printf "%s: %s\n" $t "$(command -v $t || echo -)"; done
command -v module >/dev/null && module avail 2>&1 | grep -iE 'vivado|vitis|xrt|rocm' | head
s "storage"; df -h / /local /scratch /mnt/scratch $HOME 2>/dev/null | sort -u
s "kernel build pieces (for our driver)"; ls -d /lib/modules/$(uname -r)/build 2>&1; command -v gcc make | head -2
echo; echo "SURVEY DONE"
