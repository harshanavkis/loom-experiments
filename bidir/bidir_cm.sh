#!/usr/bin/env bash
# bidir_rdma between the two U280s on perf_rdma: server on rose, client on clara
# (SWAP=1: server on clara, client on rose). OUT, PORT, SX (server args), CX
# (client args) from the environment.
B=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
mkdir -p $OUT
# RoCE counters of both U280s (cumulative in sysfs): snapshot before and after, print the difference
ns() { grep -E "^(Retrans cnt|PSN drop cnt|STRM down|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
c0=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats | ns); r0=$(ssh -n rose.dos.cit.tum.de "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
if [ "${SWAP:-0}" = 1 ]; then
  (cd $B && sudo timeout 60 $NUMA -N 1 -m ${CMEM:-1} ./bidir_rdma --server --port $PORT $SX) > $OUT/server.log 2>&1 &
  spid=$!; sleep 3
  ssh -n rose.dos.cit.tum.de "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --client 131.159.102.22 --port $PORT $CX" > $OUT/client.log 2>&1
else
  ssh -n rose.dos.cit.tum.de "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --server --port $PORT $SX" > $OUT/server.log 2>&1 &
  spid=$!; sleep 3
  (cd $B && sudo timeout 60 $NUMA -N 1 -m ${CMEM:-1} ./bidir_rdma --client 131.159.102.21 --port $PORT $CX) > $OUT/client.log 2>&1
fi
wait $spid
c1=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats | ns); r1=$(ssh -n rose.dos.cit.tum.de "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
# sysfs order: ROCE TX pkgs, PSN drop cnt, Retrans cnt, STRM down
read -r ct0 cp0 cr0 cs0 <<< "$c0"; read -r ct1 cp1 cr1 cs1 <<< "$c1"
read -r rt0 rp0 rr0 rs0 <<< "$r0"; read -r rt1 rp1 rr1 rs1 <<< "$r1"
echo "  counters this experiment: clara sent $((ct1-ct0)) RoCE pkts, retrans $((cr1-cr0)), PSN drops $((cp1-cp0)), stream down $((cs1-cs0)); rose sent $((rt1-rt0)), retrans $((rr1-rr0)), PSN drops $((rp1-rp0)), stream down $((rs1-rs0))" | tee $OUT/counters.txt
for s in client server; do h=$( { [ $s = client ] && [ "${SWAP:-0}" != 1 ]; } || { [ $s = server ] && [ "${SWAP:-0}" = 1 ]; } && echo clara || echo rose); echo "  $s (lands on $h): $(grep -E 'mean of runs|FAIL run' $OUT/$s.log | head -2 | tr '\n' ' ') $(grep -E '^(ok|FAIL) +run [0-9]+:' $OUT/$s.log | sed -E 's/.*= ([0-9.]+) GB\/s.*/\1/' | tr '\n' ' ')"; done
