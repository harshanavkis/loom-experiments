#!/usr/bin/env bash
cd /scratch/harshanavkis/loom-proj/Coyote/examples/loom
export SERVER_HOST=rose.dos.cit.tum.de SERVER_IP=131.159.102.21 SERVER_BDF=c1:00.0 SERVER_FPGA_IP=0a000003
export BIT=/home/harshanavkis/coyote-bitstreams/loom-portcnt/hw/bitstreams/cyt_top.bit
R=/home/harshanavkis/loom-experiments/runs-0928
./run_two_host.py --size 67108864 --iters 20 --gap 20 --retries 0 --tx-window 32 > $R/merge_push.log 2>&1
./run_two_host.py --pingpong-dma --size 0 --iters 32 --gap 0 --retries 0 --tx-window 32 --no-flash > $R/merge_pingpong.log 2>&1
echo DONE >> $R/merge_pingpong.log
