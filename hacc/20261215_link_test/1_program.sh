#!/usr/bin/env bash
# Program U55C device 1 (a1:00.0) of hacc-gpu-u55c-01 with loom-u55c-w38arb1g through HACC's hdev (JTAG + PCIe hot plug).
timeout --foreground 420 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; date; cd /tmp/hunnibhavi_loom && timeout 380 hdev program bitstream -d 1 -p /tmp/hunnibhavi_loom/cyt_top.bit --hotplug 1 --remote 0; echo "HDEV rc $?"; lspci -nn -s a1:00; cat /sys/bus/pci/devices/0000:a1:00.0/resource | head -6; cat /sys/bus/pci/devices/0000:a1:00.0/current_link_{speed,width}; date' 2>&1 | tr -d '\r'
echo "STEP1 END"
