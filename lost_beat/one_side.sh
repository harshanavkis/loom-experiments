#!/usr/bin/env bash
# after a failure: still broken? then reprogram ONE card ($2) and look again (pings only, no streams)
D=/home/harshanavkis/loom-experiments/lost_beat; O=$1; H=$2; export LOOM_HOG="off (no hosthog for dev runs)"
PORT=19500 $D/run.sh $O broken_$H:seq:1:0
/scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/setup_loom_hosts.sh ${IMG:-/home/harshanavkis/coyote-bitstreams/loom-switch-w38arb1g/hw/bitstreams/cyt_top.bit} none $H > $O/setup_only_$H.log 2>&1
grep -hE "^SETUP (OK|FAILED)" $O/setup_only_$H.log
PORT=19600 $D/run.sh $O after_only_$H:seq:1:0
echo "ONE SIDE RUN END"
