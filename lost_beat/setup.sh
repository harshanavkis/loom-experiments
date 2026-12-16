#!/usr/bin/env bash
# both U280s: loom-switch-w38arb1g + our driver, V80s untouched
export LOOM_HOG="off (no hosthog for dev runs)"
/scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/setup_loom_hosts.sh ${IMG:-/home/harshanavkis/coyote-bitstreams/loom-switch-w38arb1g/hw/bitstreams/cyt_top.bit} none amy rose > $1 2>&1
echo "SETUP SCRIPT END rc $?" >> $1
