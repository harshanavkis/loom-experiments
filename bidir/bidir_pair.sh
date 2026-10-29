#!/usr/bin/env bash
# bidir_rdma between any two hosts' U280s on perf_rdma: server on SRV, client
# on CLI (both over ssh, pinned to node 1). OUT, PORT, SX (server args), CX
# (client args) from the environment; prints both hosts' RoCE counter deltas
# and each side's per-run landing rate.
#   OUT=dir PORT=n SX=".." CX=".." bidir_pair.sh CLI SRV
set -u
CLI=$1; SRV=$2
declare -A PUBIP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
B=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
C=$CLI.dos.cit.tum.de; S=$SRV.dos.cit.tum.de
mkdir -p $OUT
ns() { grep -E "^(Retrans cnt|PSN drop cnt|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
c0=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); s0=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
ssh -n $S "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --server --port $PORT $SX" > $OUT/server.log 2>&1 & sp=$!
sleep 3
ssh -n $C "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --client ${PUBIP[$SRV]} --port $PORT $CX" > $OUT/client.log 2>&1
wait $sp
c1=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); s1=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
read -r ct0 cp0 cr0 <<< "$c0"; read -r ct1 cp1 cr1 <<< "$c1"; read -r st0 sp0 sr0 <<< "$s0"; read -r st1 sp1 sr1 <<< "$s1"
echo "counters: $CLI sent $((ct1-ct0)) RoCE pkts, retrans $((cr1-cr0)), PSN drops $((cp1-cp0)); $SRV sent $((st1-st0)), retrans $((sr1-sr0)), PSN drops $((sp1-sp0))"
for s in client server; do
    h=$([ $s = client ] && echo $CLI || echo $SRV)
    echo "lands on $h: $(grep -hE 'mean of runs' $OUT/$s.log | sed 's/.*: //') | runs: $(grep -hE '^(ok|FAIL) +run' $OUT/$s.log | sed -E 's/.*= ([0-9.]+) GB.*/\1/' | tr '\n' ' ')"
done
