#!/usr/bin/env bash
# Put device 1 back: our driver out, HACC's default shell (hdev revert), XRT drivers bound, my files removed.
timeout --foreground 270 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; date
sudo -n /sbin/rmmod loom_coyote; echo "RMMOD rc $?"
timeout 220 hdev program revert -d 1 --remote 0 2>&1 | grep -vE "^# |^$|Copyright"; echo "REVERT rc ${PIPESTATUS[0]}"; sleep 5
for d in a1:00.0 a1:00.1 81:00.0 81:00.1; do p=/sys/bus/pci/devices/0000:$d; echo "$d $(cat $p/vendor):$(cat $p/device) driver $(basename $(readlink -f $p/driver)) link $(cat $p/current_link_speed) x$(cat $p/current_link_width)"; done
lsmod | grep -E "loom|coyote" || echo "our driver: not loaded"; pgrep -u $(id -u) -a "hw_server|cs_server" | cut -c1-120
date' 2>&1 | tr -d '\r'
echo "STEP5 END"
