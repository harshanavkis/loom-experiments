#!/usr/bin/env bash
# pg_incast.sh (2026-10-30, for run_incast_20261030.sh; run as root on rose): kernel pktgen on the E810 netdev, UDP to amy's
# FPGA (MAC 00:0a:35:0e:24:d6, 10.0.0.1, port 9: dropped by the card's stack), 1500 B frames, one thread per CPU in CPUS.
#   pg_incast.sh conf <netdev> <gbps total> [cpu...]   configure (rate split evenly over the threads; CPUs default 4-7)
#   pg_incast.sh start | stop                   start in the background / stop and print each thread's sent count
set -u
PG=/proc/net/pktgen
CPUS="4 5 6 7"
case ${1:-} in
conf)
    NET=$2; G=$3; shift 3; [ $# -gt 0 ] && CPUS="$*"; set -- $CPUS; R=$(( G * 1000 / $# )); q=0
    modprobe pktgen || exit 1
    # 2026-10-30 23:16: the N8550 paced the E810 with PAUSE (every pktgen frame arrived, 0 switch drops): ignore PAUSE so
    # the incast stays open-loop and the switch must drop (restored when e810_link.sh down unloads ice)
    ethtool -A $NET autoneg off rx off tx off 2>&1 | head -2; echo "pause now: $(ethtool -a $NET 2>/dev/null | grep -E '^(RX|TX):' | tr -s ' ' | tr '\n' ' ')"
    for c in $CPUS; do
        echo rem_device_all > $PG/kpktgend_$c
        echo "add_device $NET@$c" > $PG/kpktgend_$c
        D=$PG/$NET@$c
        for kv in "count 0" "clone_skb 100" "pkt_size 1500" "delay 0" "rate ${R}M" "dst 10.0.0.1" "dst_mac 00:0a:35:0e:24:d6" \
                  "src_min 10.0.0.250" "src_max 10.0.0.250" "udp_src_min 9" "udp_src_max 9" "udp_dst_min 9" "udp_dst_max 9" \
                  "queue_map_min $q" "queue_map_max $q"; do
            echo "$kv" > $D || echo "pktgen: '$kv' failed on $D"
        done
        q=$((q + 1))
    done
    echo "pktgen: $NET, threads on CPUs $CPUS, ${R} Mb/s each" ;;
start)
    setsid sh -c "echo start > $PG/pgctrl" < /dev/null > /dev/null 2>&1 & ;;
stop)
    [ -e $PG/pgctrl ] && echo stop > $PG/pgctrl
    sleep 1
    for d in $PG/*@*; do [ -e $d ] && echo "$(basename $d) $(grep -oE 'pkts-sofar: [0-9]+' $d)"; done ;;
*) echo "usage: $0 conf <netdev> <gbps> | start | stop"; exit 2 ;;
esac
