#!/usr/bin/env bash
# full test_image.sh of the fixed image against loom-switch-w38arb1g's run of 2026-12-10
export LOOM_HOG="off (no hosthog for dev runs)"
/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/test_image.sh /home/harshanavkis/coyote-bitstreams/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit \
    /home/harshanavkis/loom-experiments/test_image/20261210_2303_loom-switch-w38arb1g/regress/metrics.tsv > $1 2>&1
echo "TEST SCRIPT END rc $?" >> $1
