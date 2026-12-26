#!/usr/bin/env bash
# On amy: Loom traffic inside the card (uwin_probe: CPU stores through the window into host memory, every byte checked), alone and while leaky programs start and end all the time: traffic.sh <seconds>
cd "$(dirname "$0")"; export LOOM_DEV=loom_fpga; N=${1:-20}; one() { timeout 60 ./uwin_probe 1048576 256 > $1 2>&1; echo "rc $?" >> $1; }
echo "$(date +%T) alone, 3 runs:"; for k in 1 2 3; do one t_alone_$k.log; grep -E 'bulk|PASS|FAIL|rc [1-9]' t_alone_$k.log | tr '\n' ' ' | cut -c1-200; echo; done
echo "$(date +%T) with leaky programs beside it for $N s:"; ( e=$((SECONDS + N)); n=0; while [ $SECONDS -lt $e ]; do ./release_test 20 > t_leak.log 2>&1 || { echo "LEAKY SIDE FAILED"; grep -E 'LEAK|FAIL' t_leak.log | head -3; }; n=$((n + 21)); done; echo "$n leaky programs beside the traffic" ) & l=$!
r=0; b=0; while kill -0 $l 2> /dev/null; do one t_with.log; r=$((r + 1)); grep -q 'rc 0' t_with.log && ! grep -q FAIL t_with.log || { b=$((b + 1)); cp t_with.log t_bad_$b.log; }; done; wait $l
echo "$r traffic runs, $b failed; the last: $(grep -E 'bulk' t_with.log | head -1 | cut -c1-160)"; echo "free 1 GiB pages: $(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/free_hugepages)"; echo "$(date +%T) kernel errors: $(dmesg | tail -n 2000 | grep -ciE 'oops|BUG:|WARNING:|general protection|hung task|MMU handler error')"
