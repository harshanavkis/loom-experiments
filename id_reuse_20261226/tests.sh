#!/usr/bin/env bash
# on amy, one after the other: a connection that dies (1 packet, 32 packets), the next program must not get its ID; then all IDs suspect: every further program must get another one, with a warning
K() { sudo -n dmesg | grep -c "no clean thread ID left"; }
cd ~/.cache/loom-id-reuse
for a in 1 32 all; do echo "== id_reuse $a"; sudo -n LD_LIBRARY_PATH=$PWD timeout 40 ./id_reuse $a 2>&1 | grep -v "lose" | cut -c1-118; echo "warnings so far: $(K)"; done
cd ../loom-release-test; echo "== release_test 20, no clean ID left"; b=$(K); sudo -n LOOM_DEV=loom_fpga timeout 40 ./release_test 20 2>&1 | grep -E "FAIL|LEAK|RELEASE|different thread"; echo "warnings: $(( $(K) - b )) for 22 threads"
