#!/usr/bin/env bash
# Is the card alive after the 1400 B pings? Small pings, then sizes, with the card's own counters before and after each.
timeout --foreground 120 ssh -tt -o BatchMode=yes -o ConnectTimeout=20 hacc-gpu-u55c-01 'date; st() { grep -E "^(RX|TX|ARP RX|ICMP|STRM)" /sys/kernel/loom_sysfs_0/cyt_attr_nstats | tr "\n" " "; echo; }
st; echo "== small again"; ping -c 50 -i 0.02 -W 1 -I data1 10.253.74.112 | tail -2; st
for s in 18 56 100 200 400 800 1400; do echo "== size $s: $(ping -c 10 -i 0.05 -W 1 -s $s -I data1 10.253.74.112 | grep -E "packets" )"; st; done
echo "== small at the end"; ping -c 200 -i 0.01 -W 1 -I data1 10.253.74.112 | tail -2; st
ethtool data1 2>/dev/null | grep -iE "speed|link|FEC"; ethtool --show-fec data1 2>&1 | head -5; date' 2>&1 | tr -d '\r'
echo "STEP3 END"
