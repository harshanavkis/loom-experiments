#!/usr/bin/env bash
export LOOM_HOG="off (no hosthog for dev runs)" NO_SETPCI=1; R=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/scripts/run_vm.sh
RAM_MB=49152 DT_SIZE=1048576 DT_ITERS=1000 bash $R dmatest; echo "CHAIN big dmatest rc $?"
bash $R check; echo "CHAIN gpu guest check rc $?"
echo "CHAIN END"
