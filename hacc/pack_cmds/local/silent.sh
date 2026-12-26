#!/usr/bin/env bash
# On the GPU server, both cards up and SILENT since a while: has the network switch forgotten GPU 1's card, and does cThread::announce help? silent.sh <HH:MM:SS to start>     (stores only, no loads)
# One ping to card 81; if it is lost: ping-pong with card a1 sending first, with the old library, then with the new one (new/libcoyote.so, announces at connect); if it arrives nothing else is done
W=/tmp/hunnibhavi_loom; cd $W; export LOOM_LAND_CTL=keep; while [ "$(date +%s)" -lt "$(date -d "$1" +%s)" ]; do sleep 1; done
n() { for i in loom_sysfs_0 loom_sysfsb_0; do echo "   $i $(tr -s ' ' < /sys/kernel/$i/cyt_attr_nstats | grep -E '^(RX|TX|ARP|ICMP|IBV|Retr)' | sed 's/ pkgs//' | tr '\n' ';')"; done; }
slots() { echo "   packets under way for ever: a1 $(LD_LIBRARY_PATH=$W LOOM_DEV=loom_fpga timeout 10 ./csrs 67 2> /dev/null | awk '$1 == 67 {print $NF}'), 81 $(LD_LIBRARY_PATH=$W LOOM_DEV=loom_fpgab timeout 10 ./csrs 67 2> /dev/null | awk '$1 == 67 {print $NF}')"; }
pp() { LD_LIBRARY_PATH=$2 LOOM_DEV=loom_fpgab timeout 14 ./uwin_pingpong_v --server --port $3 --size 64 --rounds 2100 > .s 2>&1 & sleep 2; LD_LIBRARY_PATH=$2 LOOM_DEV=loom_fpga timeout 10 ./uwin_pingpong_v --client 127.0.0.1 --port $3 --size 64 --rounds 2100 > .c 2>&1; r=$?; wait
    echo "$(date +%T) $1 library, card a1 sends first: rc $r, $(grep -E 'PINGPONG (PASS|FAIL)|TIMEOUT|timeout' .c | tail -1)"; n; slots; }
echo "$(date +%T) after silence:"; n; ping -c 1 -W 1 -s 56 10.253.74.114 > .p; echo "ping to card 81: $(grep -oE '[0-9]+ received' .p)"; n | tail -1
if grep -q ' 0 received' .p; then P=$((21100 + RANDOM % 500 * 4)); pp OLD $W $P; pp NEW $W/new $((P + 1)); else echo "the switch still knows card 81"; fi; echo "$(date +%T) END"
