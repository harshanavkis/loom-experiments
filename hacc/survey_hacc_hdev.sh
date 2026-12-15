#!/usr/bin/env bash
# Read-only: HACC's hdev tool (programming, drivers, reboot), Vivado versions, host settings.
export TERM=xterm
s() { echo; echo "== $*"; }
date
s "Vivado"; ls -d /tools/Xilinx/Vivado/* /tools/Xilinx/Vivado_Lab/* /tools/Xilinx/20*/Vivado* 2>/dev/null
s "hdev program"; timeout 10 hdev program --help 2>&1 | head -40
for c in bitstream driver coyote vivado revert; do s "hdev program $c"; timeout 10 hdev program $c --help 2>&1 | head -25; done
s "hdev set"; timeout 10 hdev set --help 2>&1 | head -30
s "hdev reboot"; timeout 10 hdev reboot --help 2>&1 | head -15
s "hdev files"; ls -d /opt/hdev/* /opt/hdev/cli/* 2>/dev/null | head -60
s "sudo calls in hdev"; grep -rhoE 'sudo [^|;)"]{1,90}' /opt/hdev/cli 2>/dev/null | sort | uniq -c | sort -rn | head -60
s "device table"; cat /opt/hdev/devices_acap_fpga /opt/hdev/cli/devices_acap_fpga 2>/dev/null | head
echo; echo "SURVEY DONE"
