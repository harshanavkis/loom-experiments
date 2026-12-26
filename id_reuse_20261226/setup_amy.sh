#!/usr/bin/env bash
# program amy's U280 and load the staged driver (as driver_release_20261226/chain.sh does): setup_amy.sh [image, default loom-switch-w38hdr1g]
export LOOM_HOG=dev; C=/scratch/harshanavkis/loom-proj/Coyote; BIT=$(find ~/coyote-bitstreams/${1:-loom-switch-w38hdr1g} -name cyt_top.bit | head -1)
cd $C && timeout 600 scripts/fpga/setup_loom_hosts.sh $BIT none amy; echo "SETUP SCRIPT ENDED rc $?"
