#!/usr/bin/env bash
cd /scratch/harshanavkis/loom-proj/Coyote/examples/loom
export SERVER_HOST=rose.dos.cit.tum.de SERVER_IP=131.159.102.21 SERVER_BDF=c1:00.0 SERVER_FPGA_IP=0a000003
export BIT=/home/harshanavkis/coyote-bitstreams/loom-portcnt/hw/bitstreams/cyt_top.bit
./run_two_host.py --size 67108864 --iters 20 --gap 20 --retries 0 --tx-window 32 > /home/harshanavkis/loom-experiments/runs-0928/rose_push.log 2>&1
echo "EXIT $?" >> /home/harshanavkis/loom-experiments/runs-0928/rose_push.log
