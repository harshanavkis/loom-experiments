#!/usr/bin/env bash
# Device 2 (81:00.0, 10.253.74.114, 00:0A:35:0F:52:18): program, link, narrow the ping size that stops the card, restore.
timeout --foreground 420 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; date; W=/tmp/hunnibhavi_loom; D=/sys/bus/pci/devices/0000:81:00.0
[ $(date +%H%M) -lt 1152 ] || { echo "TOO LATE, not started"; exit 1; }
timeout 170 hdev program bitstream -d 2 -p $W/cyt_top.bit --hotplug 1 --remote 0 > $W/prog3.log 2>&1; echo "HDEV rc $?"; grep -E "ERROR|startup" $W/prog3.log
echo "81:00.0 id $(cat $D/device) link $(cat $D/current_link_speed) x$(cat $D/current_link_width)"; sed -n "1p;5p" $D/resource
if [ "$(cat $D/device)" = 0x913f ]; then
 sudo -n /sbin/insmod $W/driver/build_qdma/loom_coyote.ko ip_addr=0x0AFD4A72 mac_addr=000A350F5218; echo "INSMOD rc $?"; sleep 3
 st() { grep -E "^(RX|TX|ICMP|STRM)" /sys/kernel/loom_sysfs_0/cyt_attr_nstats | tr "\n" " "; echo; }
 st; for s in 56 400 440 460 480 500 520 560 600 700 800; do echo "size $s: $(ping -c 10 -i 0.05 -W 1 -s $s -I data1 10.253.74.114 | grep packets)"; st; grep -q "STRM down: 1" /sys/kernel/loom_sysfs_0/cyt_attr_nstats && { echo "STUCK at size $s"; break; }; done
 sudo -n /sbin/rmmod loom_coyote; echo "RMMOD rc $?"
fi
timeout 170 hdev program revert -d 2 --remote 0 > $W/revert2.log 2>&1; echo "REVERT rc $?"; grep -E "ERROR|Done pin" $W/revert2.log; sleep 5
for d in a1:00.0 a1:00.1 81:00.0 81:00.1; do p=/sys/bus/pci/devices/0000:$d; echo "$d $(cat $p/device) driver $(basename $(readlink -f $p/driver)) x$(cat $p/current_link_width)"; done
lsmod | grep -E "loom|coyote" || echo "our driver: not loaded"; date' 2>&1 | tr -d '\r'
echo "STEP6 END"
