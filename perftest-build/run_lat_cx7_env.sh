#!/usr/bin/env bash
# perftest latency on the ConnectX-7s: jamie (client, NUMA 0) -> ian (server,
# NUMA 1), mlx5_0 at 200 Gb/s, direct link, RoCE v2 GID 3 (IPv4 link-local,
# netdev MTU 1500 -> RoCE MTU 1024). Nothing on either host is reconfigured.
# usage: run_lat_cx7.sh <write|read> <bytes> <tag> [extra perftest args]
set -u; PREENV=${PREENV:-X=1}
OP=$1; SIZE=$2; TAG=$3; shift 3; EXTRA="$*"
D=/home/harshanavkis/loom-experiments/perftest-build
OUT=$D/runs/lat_cx7; mkdir -p $OUT
BIN=$D/install/bin/ib_${OP}_lat
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
ARGS="-d mlx5_0 -i 1 -x 3 -s $SIZE -n 10000 -F $EXTRA"
ssh -o BatchMode=yes ian.dos.cit.tum.de "sudo env $PREENV $NUMA -N 1 -m 1 $BIN $ARGS > $OUT/$TAG.server.txt 2>&1" &
SRV=$!
sleep 2
ssh -o BatchMode=yes jamie.dos.cit.tum.de "sudo env $PREENV $NUMA -N 0 -m 0 $BIN $ARGS 169.254.200.175 > $OUT/$TAG.client.txt 2>&1"
wait $SRV
inl=$(grep -o 'Max inline data *: *[0-9]*' $OUT/$TAG.client.txt | grep -o '[0-9]*$')
printf '%-22s inline=%-4s ' "$TAG" "$inl"
grep -A1 -E '#bytes' $OUT/$TAG.client.txt | tail -1
