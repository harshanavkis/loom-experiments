#!/usr/bin/env bash
# run_e810.sh plus a before/after diff of both NICs' drop/pause counters.
# usage: run_with_eth.sh <uni|bidir> <msg_bytes> <qps> <tag>
D=/home/harshanavkis/loom-experiments/perftest-build
snap() { bash $D/ethsnap.sh enp65s0f0np0 > $D/runs/$5.clara_eth$1; ssh -o BatchMode=yes amy.dos.cit.tum.de "bash $D/ethsnap.sh enp97s0np0" > $D/runs/$5.amy_eth$1; }
mkdir -p $D/runs
snap 0 "$@"
$D/run_e810.sh "$@" | tail -3
snap 1 "$@"
for h in clara amy; do
  paste -d' ' $D/runs/$4.${h}_eth0 $D/runs/$4.${h}_eth1 | awk -v h=$h '{n=NF/2; if ($n != $NF) printf "%s %s +%d\n", h, $1, $NF-$n}'
done
