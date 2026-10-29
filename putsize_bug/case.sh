#!/usr/bin/env bash
# case.sh NAME SIZE "SERVER_ARGS" "CLIENT_ARGS": rose's V80 -> amy, one ce_remote run;
# prints the result and, if it failed or hung, sets both hosts up again.
set -u
NAME=$1; SIZE=$2; SX=$3; CX=$4
D=/home/harshanavkis/loom-experiments/putsize_bug; CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
P=$((20000 + RANDOM % 4000 * 2))
ssh -n amy.dos.cit.tum.de "cd $CE && sudo stdbuf -oL timeout 120 $NUMA ./ce_remote --server --size $SIZE --port $P $SX" > $D/$NAME.server.log 2>&1 & sp=$!
sleep 4
ssh -n rose.dos.cit.tum.de "cd $CE && sudo stdbuf -oL timeout 100 $NUMA ./ce_remote --client 131.159.102.20 --port $P $CX" > $D/$NAME.client.log 2>&1; rc=$?
wait $sp
echo "== $NAME (size $SIZE, server '$SX', client '$CX'): client exit $rc"
grep -E '^(ok|FAIL) +copy' $D/$NAME.server.log | sed -E 's/, first data.*//; s/[0-9]+ of [0-9]+ words wrong/&/' | cut -c1-150 | head -4
grep -E 'MMU write FSM' $D/$NAME.server.log | head -2 | sed 's/^ */   /'
if [ $rc != 0 ]; then
    echo "   -> stuck; setting up again"
    /scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/setup_loom_hosts.sh /home/harshanavkis/coyote-bitstreams/loom-switch-coalesce-clean/hw/bitstreams/cyt_top.bit /home/harshanavkis/coyote-bitstreams/loom-ce-get/cyt_top.pdi amy rose 2>&1 | grep -E '^SETUP'
fi
