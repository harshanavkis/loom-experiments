#!/usr/bin/env bash
# Both cards' network counters once a second while the driver is loaded: watch_net.sh     (runs on the GPU server, reads sysfs only). Prints a line when a resend, a duplicate or a loss appears, and one every 60 s.
# lost to 81 = sent by a1 - received by 81, lost to a1 = sent by 81 - received by a1 (the numbers of packets under way make them jump by a few while traffic runs: only what STAYS is lost)
A=/sys/kernel/loom_sysfs_0/cyt_attr_nstats; B=/sys/kernel/loom_sysfsb_0/cyt_attr_nstats; f() { tr -s ' ' < $1 | awk -F': ' '/^IBV RX/{r=$2} /^IBV TX/{t=$2} /^PSN/{p=$2} /^Retr/{x=$2} /^ARP TX/{a=$2} /^RX/{q=$2} /^STRM/{s=$2} END {print r, t, p, x, a, q, s}'; }
o=""; k=0; until [ -r $B ]; do sleep 1; done; echo "$(date +%T) start"
while [ -r $A ] && [ -r $B ]; do set -- $(f $A) $(f $B); n="$3 $4 $10 $11 $7 $14"; n="$3 $4 ${10} ${11} $7 ${14}"
    [ "$n" != "$o" ] || [ $((k % 60)) = 0 ] && echo "$(date +%T) a1: resent $4, duplicates $3, ARP sent $5 | 81: resent ${11}, duplicates ${10}, ARP sent ${12} | sent by a1 $2, by 81 $9 | difference to 81 $(($2 - $8)), to a1 $(($9 - $1)) | link down $7 ${14}"; o=$n; k=$((k + 1)); sleep 1; done; echo "$(date +%T) end"
