#!/usr/bin/env bash
# E4: the Section 2 dispatch / combine on Loom, sender side (Fig 3's end point: busy until the arrival
# signal is issued), from amy's V80 through both U280 switches into rose's host memory (rose's V80 is
# gone from the bus since 2026-10-10; --land-host). ce_dispatch (Coyote examples/loom_ce/sw), cards on the
# standard images (~/loom-experiments/images.sh, scripts/fpga/setup_loom_hosts.sh). Run on clara:
#   bash ~/loom-experiments/e4/run_e4_dispatch.sh        -> ~/loom-experiments/e4/<time>_dispatch_host/
# LAND=v80: into rose's V80 HBM instead, its copy engine acks the signal (delivery = ack back minus the
# ack's one-way trip; the 0-token run is the bare flag round trip) -> <time>_dispatch_v80/
set -uo pipefail
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
LAND=${LAND:-host}
O=$HOME/loom-experiments/e4/$(date -u +%Y%m%d_%H%M)_dispatch_$LAND; mkdir -p $O
LH=""; [ $LAND = host ] && LH="--land-host"
RUNS=${RUNS:-22}; PORT=19920
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for c in "dispatch 0 7168" "dispatch 1 7168" "dispatch 16 7168" "dispatch 128 7168" \
         "combine 1 14336" "combine 16 14336" "combine 128 14336"; do
    set -- $c; op=$1; T=$2; H=$3; PORT=$((PORT + 2)); L=$O/${op}_t$T
    cb=""; [ $op = combine ] && cb="--combine"
    echo "== $(date +%T) $op $T tokens"
    on rose "cd $CE && sudo stdbuf -oL timeout 600 $NUMA ./ce_dispatch --server $LH --tokens $T --H $H $cb --runs $RUNS --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $CE && sudo stdbuf -oL timeout 590 $NUMA ./ce_dispatch --client 131.159.102.21 --tokens $T --H $H $cb --runs $RUNS --port $PORT" > $L.client.log 2>&1
    wait $sp
    grep -hE "^(dispatch|combine) [0-9]+ tokens|DISPATCH|wrong" $L.client.log $L.server.log
done
echo "== $(date +%T) done: $O"
