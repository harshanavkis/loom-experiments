#!/usr/bin/env bash
# On the GPU server, right after both cards were programmed and before any other traffic: cold.sh old new ... : ping-pong (CPU stores only) with card a1 sending first, card 81 only waiting, with the old library (old/) or the new one (announces at connect)
W=/tmp/hunnibhavi_loom; cd $W; export LOOM_LAND_CTL=keep; P=$((21100 + RANDOM % 2000))
n() { for i in loom_sysfs_0 loom_sysfsb_0; do echo "   $i $(tr -s ' ' < /sys/kernel/$i/cyt_attr_nstats | grep -E '^(RX|TX|ARP|ICMP|IBV|Retr)' | sed 's/ pkgs//' | tr '\n' ';')"; done; }
slots() { echo "   packets under way for ever: a1 $(LD_LIBRARY_PATH=$W LOOM_DEV=loom_fpga timeout 10 ./csrs 67 2> /dev/null | awk '$1 == 67 {print $NF}'), 81 $(LD_LIBRARY_PATH=$W LOOM_DEV=loom_fpgab timeout 10 ./csrs 67 2> /dev/null | awk '$1 == 67 {print $NF}')"; }
echo "$(date +%T) before any traffic"; n
for v in "$@"; do P=$((P + 1)); L=$W; [ $v = old ] && L=$W/old; LD_LIBRARY_PATH=$L LOOM_DEV=loom_fpgab timeout 12 ./uwin_pingpong_v --server --port $P --size 64 --rounds 2100 > .s 2>&1 & sleep 2; LD_LIBRARY_PATH=$L LOOM_DEV=loom_fpga timeout 8 ./uwin_pingpong_v --client 127.0.0.1 --port $P --size 64 --rounds 2100 > .c 2>&1; r=$?; wait
    echo "$(date +%T) $v library ($(md5sum $L/libcoyote.so | cut -c1-8)), a1 sends first: rc $r $(grep -oE 'PINGPONG (PASS|FAIL).*' .c | tail -1) $([ $r = 124 ] && echo NO ANSWER)"; n; slots; done
