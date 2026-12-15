#!/usr/bin/env bash
export LOOM_HOG="off (no hosthog for dev runs)" NO_SETPCI=1
for m in regs dmatest; do bash /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/scripts/run_vm.sh $m; echo "CHAIN $m rc $?"; done
echo "CHAIN END"
