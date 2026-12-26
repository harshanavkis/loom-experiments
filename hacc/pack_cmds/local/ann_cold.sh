#!/usr/bin/env bash
# On the GPU server right after programming, before any traffic: which card does the switch know? a1's driver without the timer, 81's with announce_ms=250. Two pings each to the address the server still remembers (no broadcast first)
n() { for i in loom_sysfs_0 loom_sysfsb_0; do echo "   $i $(tr -s ' ' < /sys/kernel/$i/cyt_attr_nstats | grep -E '^(RX|TX|ARP|ICMP)' | sed 's/ pkgs//' | tr '\n' ';')"; done; }
echo "options: a1 announce_ms=$(cat /sys/module/loom_coyote/parameters/announce_ms), 81 announce_ms=$(cat /sys/module/loom_coyoteb/parameters/announce_ms)"; echo "$(date +%T) before any traffic"; n; ip neigh show | grep -E '10\.253\.74\.11[24]'
for i in 112 114; do echo "$(date +%T) two pings to .$i ($([ $i = 112 ] && echo 'a1, no timer' || echo '81, timer')): $(ping -c 2 -i 0.3 -W 1 -s 56 10.253.74.$i | grep -oE '[0-9]+ received')"; done; n; sleep 4; echo "$(date +%T) 4 s later"; n; ip neigh show | grep -E '10\.253\.74\.11[24]'
