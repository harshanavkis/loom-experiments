#!/usr/bin/env bash
# Regression of loom-ce-rd64 again (run 2 at 19:49 had rose's V80 off the bus:
# JTAG hang). Waits for tmux rd64 and e2_cpu to release the cards.
while tmux has-session -t rd64 2>/dev/null || tmux has-session -t e2_cpu 2>/dev/null; do sleep 30; done
/scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/test_build.sh ce build_oct07_rd64 loom-ce-rd64 /home/harshanavkis/loom-experiments/regress/20261007_loom-ce-prog2/metrics.tsv
