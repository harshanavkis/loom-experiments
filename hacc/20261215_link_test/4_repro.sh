#!/usr/bin/env bash
# Fresh image, then: many small pings, 10 s idle, small again, then growing sizes until the card stops answering.
timeout --foreground 270 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; date
sudo -n /sbin/rmmod loom_coyote; echo "RMMOD rc $?"
timeout 200 hdev program bitstream -d 1 -p /tmp/hunnibhavi_loom/cyt_top.bit --hotplug 1 --remote 0 > /tmp/hunnibhavi_loom/prog2.log 2>&1; echo "HDEV rc $?"; grep -E "ERROR|startup" /tmp/hunnibhavi_loom/prog2.log
[ "$(cat /sys/bus/pci/devices/0000:a1:00.0/device)" = 0x913f ] || { echo "card not back"; exit 1; }
sudo -n /sbin/insmod /tmp/hunnibhavi_loom/driver/build_qdma/loom_coyote.ko ip_addr=0x0AFD4A70 mac_addr=000A350F5D60; echo "INSMOD rc $?"; sleep 3
st() { grep -E "^(RX|TX|ARP RX|ICMP|STRM)" /sys/kernel/loom_sysfs_0/cyt_attr_nstats | tr "\n" " "; echo; }
p() { echo "$1: $(ping -c $2 -i $3 -W 1 -s $4 -I data1 10.253.74.112 | grep packets)"; st; }
date; st; p "small x500" 500 0.01 56; sleep 10; p "after 10 s idle" 20 0.05 56
for s in 18 64 100 200 400 800 1000 1200 1300 1400 1472; do p "size $s" 10 0.05 $s; grep -q "STRM down: 1" /sys/kernel/loom_sysfs_0/cyt_attr_nstats && { echo "STUCK at size $s"; break; }; done; date' 2>&1 | tr -d '\r'
echo "STEP4 END"
