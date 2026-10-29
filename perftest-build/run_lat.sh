#!/usr/bin/env bash
# perftest latency, clara (client) -> amy (server), E810 irdma0 RoCE v2, NUMA 0.
# usage: run_lat.sh <write|read> <bytes> <tag> [extra perftest args]
set -u
OP=$1; SIZE=$2; TAG=$3; shift 3; EXTRA="$*"
D=/home/harshanavkis/loom-experiments/perftest-build
OUT=$D/runs/lat; mkdir -p $OUT
BIN=$D/install/bin/ib_${OP}_lat
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
ARGS="-d irdma0 -i 1 -x 1 -s $SIZE -n 10000 -F $EXTRA"
ssh -o BatchMode=yes amy.dos.cit.tum.de "sudo $NUMA -N 0 -m 0 $BIN $ARGS > $OUT/$TAG.server.txt 2>&1" &
SRV=$!
sleep 2
sudo $NUMA -N 0 -m 0 $BIN $ARGS 10.9.9.1 > $OUT/$TAG.client.txt 2>&1
wait $SRV
inl=$(grep -o 'Max inline data *: *[0-9]*' $OUT/$TAG.client.txt | grep -o '[0-9]*$')
printf '%-22s inline=%-4s ' "$TAG" "$inl"
grep -A1 -E '#bytes' $OUT/$TAG.client.txt | tail -1
