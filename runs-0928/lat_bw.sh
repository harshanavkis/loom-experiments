#!/usr/bin/env bash
cd /scratch/harshanavkis/loom-proj/Coyote/examples/loom
export BIT=/home/harshanavkis/coyote-bitstreams/loom-portcnt/hw/bitstreams/cyt_top.bit
./run_two_host.py --pingpong --size 0 --iters 32 --gap 0 --retries 0 --tx-window 32 --no-flash > ~/loom-experiments/runs-0928/pingpong.log 2>&1
./run_two_host.py --size 67108864 --iters 20 --gap 20 --retries 0 --tx-window 32 --no-flash > ~/loom-experiments/runs-0928/push64M.log 2>&1
echo ALL-DONE >> ~/loom-experiments/runs-0928/push64M.log
