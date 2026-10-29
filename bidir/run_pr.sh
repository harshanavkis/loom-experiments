#!/usr/bin/env bash
# Stock perf_rdma (examples/09_perf_rdma, built with asserts in
# ~/loom-experiments/perf_rdma_stock_asserts) between two U280s on
# perf_rdma-ackgap16: server on SRV, client on CLI, both pinned to node 1.
#   run_pr.sh TAG SRV CLI OP     OP: 1 = WRITE, 0 = READ (the client is the requester)
# Logs ~/loom-experiments/bidir/PR_<TAG>_{server,client}.log; prints both
# hosts' RoCE counter deltas. Waits until the server's QP port is free first.
set -u
TAG=$1; SRV=$2; CLI=$3; OP=$4
declare -A PUBIP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
P=/home/harshanavkis/loom-experiments/perf_rdma_stock_asserts
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
L=/home/harshanavkis/loom-experiments/bidir
S=$SRV.dos.cit.tum.de; C=$CLI.dos.cit.tum.de
ARGS=${ARGS:-"-o $OP -x 64 -X 4194304 -r 10"}; TMO=${TMO:-150}
ns() { grep -E "^(Retrans cnt|PSN drop cnt|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
for i in $(seq 1 30); do
    ssh -n $S "ss -tan | grep -q ':18488 '" || break
    sleep 5
done
s0=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); c0=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
ssh -n $S "cd $P/server && sudo timeout $TMO stdbuf -oL $NUMA -N 1 -m 1 ./test $ARGS" > $L/PR_${TAG}_server.log 2>&1 & sp=$!
sleep 4
ssh -n $C "cd $P/client && sudo timeout $((TMO - 10)) stdbuf -oL $NUMA -N 1 -m 1 ./test -i ${PUBIP[$SRV]} $ARGS" > $L/PR_${TAG}_client.log 2>&1
echo "client exit $?"
wait $sp; echo "server exit $?"
s1=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); c1=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
read -r st0 sp0 sr0 <<< "$s0"; read -r st1 sp1 sr1 <<< "$s1"; read -r ct0 cp0 cr0 <<< "$c0"; read -r ct1 cp1 cr1 <<< "$c1"
echo "counters: $SRV sent $((st1-st0)) pkts, retrans $((sr1-sr0)), PSN drops $((sp1-sp0)); $CLI sent $((ct1-ct0)), retrans $((cr1-cr0)), PSN drops $((cp1-cp0))"
