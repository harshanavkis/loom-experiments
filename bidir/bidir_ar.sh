#!/usr/bin/env bash
# bidir_rdma between amy (client, 0a000001) and rose (server, 0a000003), both
# U280s on perf_rdma; both cards' shell DMA counters sampled (hsample.py).
# Usage: bidir_ar.sh TAG NAME PORT "SX (rose)" "CX (amy)"
set -u
TAG=$1; NAME=$2; PORT=$3; SX=$4; CX=$5
D=/home/harshanavkis/loom-experiments/bidir
B=/home/harshanavkis/loom-experiments/perf_rdma_landing/build
S=/home/harshanavkis/loom-experiments/bidir/hs; mkdir -p $S
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
A=amy.dos.cit.tum.de; R=rose.dos.cit.tum.de
OUT=$D/${TAG}_$NAME; mkdir -p $OUT
ns() { grep -E "^(Retrans cnt|PSN drop cnt|STRM down|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
a0=$(ssh -n $A "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns); r0=$(ssh -n $R "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
ssh -n $A "sudo python3 $D/hsample.py 14 > /tmp/${TAG}_${NAME}_amy.hs" & ha=$!
ssh -n $R "sudo python3 $D/hsample.py 14 > /tmp/${TAG}_${NAME}_rose.hs" & hr=$!
sleep 1
ssh -n $R "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --server --port $PORT $SX" > $OUT/server.log 2>&1 &
sp=$!; sleep 3
ssh -n $A "cd $B && sudo timeout 60 $NUMA -N 1 -m 1 ./bidir_rdma --client 131.159.102.21 --port $PORT $CX" > $OUT/client.log 2>&1
wait $sp $ha $hr
a1=$(ssh -n $A "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns); r1=$(ssh -n $R "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
ssh -n $A "cat /tmp/${TAG}_${NAME}_amy.hs; rm -f /tmp/${TAG}_${NAME}_amy.hs" > $S/${TAG}_${NAME}_amy.hs
ssh -n $R "cat /tmp/${TAG}_${NAME}_rose.hs; rm -f /tmp/${TAG}_${NAME}_rose.hs" > $S/${TAG}_${NAME}_rose.hs
read -r at0 ap0 ar0 as0 <<< "$a0"; read -r at1 ap1 ar1 as1 <<< "$a1"
read -r rt0 rp0 rr0 rs0 <<< "$r0"; read -r rt1 rp1 rr1 rs1 <<< "$r1"
echo "== $NAME (port $PORT): amy sent $((at1-at0)), retrans $((ar1-ar0)), PSN drops $((ap1-ap0)), stream down $((as1-as0)); rose sent $((rt1-rt0)), retrans $((rr1-rr0)), PSN drops $((rp1-rp0)), stream down $((rs1-rs0))" | tee $OUT/counters.txt
for s in client server; do h=$([ $s = client ] && echo amy || echo rose); r=$(grep -E '^(ok|FAIL)  +run' $OUT/$s.log | sed -E 's/.*= ([0-9.]+) GB.*/\1/' | tr '\n' ' '); [ -n "$r" ] && echo "   lands on $h: $(grep -h 'mean of runs' $OUT/$s.log | sed 's/.*: //') | runs: $r"; done
