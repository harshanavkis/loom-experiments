#!/usr/bin/env bash
cd /scratch/harshanavkis/loom-proj/Coyote/examples/loom
export BIT=/home/harshanavkis/coyote-bitstreams/loom-portcnt/hw/bitstreams/cyt_top.bit
R=/home/harshanavkis/loom-experiments/runs-0928
./run_two_host.py --size 0 --iters 32 --gap 0 --retries 0 --tx-window 32 > $R/loom_push_sweep.log 2>&1
./run_two_host.py --pingpong --size 0 --iters 32 --gap 0 --retries 0 --tx-window 32 --no-flash > $R/loom_pingpong_sweep.log 2>&1
echo SWEEP-DONE >> $R/loom_pingpong_sweep.log
