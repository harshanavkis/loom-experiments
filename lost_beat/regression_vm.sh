#!/usr/bin/env bash
# the VM steps of test_image.sh again, with run_vm.sh clearing a root-owned lock file
export LOOM_HOG="off (no hosthog for dev runs)" SKIP="regress ra ptdma order irq"
/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/test_image.sh /home/harshanavkis/coyote-bitstreams/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit > $1 2>&1
echo "TEST SCRIPT END rc $?" >> $1
