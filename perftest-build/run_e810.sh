#!/usr/bin/env bash
# One perftest ib_write_bw run between clara (client) and amy (server) on the
# E810s (irdma0, RoCE v2 GID 1, 10.9.9.x), both pinned to NUMA 0 (the NIC's
# node), with a 1 s sampler of the NIC's own IPv4 byte counters on each host.
# usage: run_e810.sh <uni|bidir> <msg_bytes> <qps> <tag>
set -u
MODE=$1; SIZE=$2; QPS=$3; TAG=$4
D=/home/harshanavkis/loom-experiments/perftest-build
OUT=$D/runs/$TAG; mkdir -p $OUT
BW=$D/install/bin/ib_write_bw
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
HC=/sys/class/infiniband/irdma0/ports/1/hw_counters
DUR=12
B=""; [ "$MODE" = bidir ] && B="-b"
ARGS="-d irdma0 -i 1 -x 1 -q $QPS -s $SIZE -D $DUR -F --report_gbits $B"
SAMPLER="for i in \$(seq 1 20); do echo \"\$(date +%s.%N) \$(cat $HC/ip4InOctets) \$(cat $HC/ip4OutOctets) \$(cat $HC/RetransSegs) \$(cat $HC/ip4InDiscards)\"; sleep 1; done"

ssh -o BatchMode=yes amy.dos.cit.tum.de "bash -c '$SAMPLER' > $OUT/amy_ctr.txt" &
bash -c "$SAMPLER" > $OUT/clara_ctr.txt &
ssh -o BatchMode=yes amy.dos.cit.tum.de "sudo $NUMA -N 0 -m 0 $BW $ARGS > $OUT/amy_server.txt 2>&1" &
SRV=$!
sleep 2
sudo $NUMA -N 0 -m 0 $BW $ARGS 10.9.9.1 > $OUT/clara_client.txt 2>&1
wait $SRV
wait
echo "== $TAG ($MODE, $SIZE B, $QPS QP)"
grep -A1 -E '#bytes' $OUT/clara_client.txt | tail -1 | sed 's/^/client: /'
grep -A1 -E '#bytes' $OUT/amy_server.txt | tail -1 | sed 's/^/server: /'
# Steady-state rates from the counters: samples 4..10 (inside the 12 s run).
for h in clara amy; do
  awk -v h=$h 'NR==4{t0=$1;i0=$2;o0=$3;r0=$4;d0=$5} NR==10{t1=$1;i1=$2;o1=$3;r1=$4;d1=$5}
    END{dt=t1-t0; printf "%-5s NIC in %.2f GB/s  out %.2f GB/s  (IP bytes, 1e9)  retrans %d  in-discards %d\n",
        h,(i1-i0)/dt/1e9,(o1-o0)/dt/1e9,r1-r0,d1-d0}' $OUT/${h}_ctr.txt
done
