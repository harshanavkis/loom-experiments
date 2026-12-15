#!/usr/bin/env bash
# Driver with card 1's HACC identity (device table: 10.253.74.112, 00:0A:35:0F:5D:60), then ping it from the host's 100G port.
timeout --foreground 150 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'date; KO=/tmp/hunnibhavi_loom/driver/build_qdma/loom_coyote.ko
echo "== ping before the driver"; ping -c 2 -W 1 -I data1 10.253.74.112 | tail -3
sudo -n /sbin/insmod $KO ip_addr=0x0AFD4A70 mac_addr=000A350F5D60; echo "INSMOD rc $?"; sleep 4
sudo -n /usr/bin/dmesg | grep -iE "coyote|loom|a1:00.0|BUG|Oops" | tail -40
ls -l /dev/loom_fpga* /sys/kernel/loom_sysfs_0 2>&1 | head -20
for a in cyt_attr_ip cyt_attr_mac cyt_attr_cnfg cyt_attr_nstats; do echo "-- $a"; cat /sys/kernel/loom_sysfs_0/$a 2>&1 | head -40; done
echo "== ping through the switch"; ping -c 10 -i 0.2 -W 1 -I data1 10.253.74.112; echo "PING rc $?"; ip neigh show dev data1 | head
echo "== large ping"; ping -c 5 -i 0.2 -W 1 -s 1400 -I data1 10.253.74.112 | tail -3
echo "-- nstats after"; cat /sys/kernel/loom_sysfs_0/cyt_attr_nstats 2>&1 | head -40; date' 2>&1 | tr -d '\r'
echo "STEP2 END"
