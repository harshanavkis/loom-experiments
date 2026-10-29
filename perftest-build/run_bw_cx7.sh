#!/usr/bin/env bash
# ib_write_bw on the ConnectX-7s: jamie (client, NUMA 0) -> ian (server,
# NUMA 1), mlx5_0, 200 Gb/s direct, GID 3, RoCE MTU 1024 (netdev MTU 1500,
# left as is). Rates from the IB port counters (port_xmit/rcv_data are in
# 4-byte words), sampled 1 s, steady state.
# usage: run_bw_cx7.sh <uni|bidir> <msg_bytes> <qps> <tag>
set -u
MODE=$1; SIZE=$2; QPS=$3; TAG=$4
D=/home/harshanavkis/loom-experiments/perftest-build
OUT=$D/runs/bw_cx7/$TAG; mkdir -p $OUT
BW=$D/install/bin/ib_write_bw
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
C=/sys/class/infiniband/mlx5_0/ports/1/counters
H=/sys/class/infiniband/mlx5_0/ports/1/hw_counters
B=""; [ "$MODE" = bidir ] && B="-b"
ARGS="-d mlx5_0 -i 1 -x 3 -q $QPS -s $SIZE -D 12 -F --report_gbits $B"
SAMPLER="for i in \$(seq 1 20); do echo \"\$(date +%s.%N) \$(cat $C/port_rcv_data) \$(cat $C/port_xmit_data) \$(cat $H/out_of_sequence 2>/dev/null || echo 0)\"; sleep 1; done"
ssh -o BatchMode=yes ian.dos.cit.tum.de "bash -c '$SAMPLER' > $OUT/ian_ctr.txt" &
ssh -o BatchMode=yes jamie.dos.cit.tum.de "bash -c '$SAMPLER' > $OUT/jamie_ctr.txt" &
ssh -o BatchMode=yes ian.dos.cit.tum.de "sudo $NUMA -N 1 -m 1 $BW $ARGS > $OUT/server.txt 2>&1" &
SRV=$!
sleep 2
ssh -o BatchMode=yes jamie.dos.cit.tum.de "sudo $NUMA -N 0 -m 0 $BW $ARGS 169.254.200.175 > $OUT/client.txt 2>&1"
wait $SRV; wait
printf '%-18s perftest %s Gb/s | ' "$TAG" "$(grep -A1 -E '#bytes' $OUT/client.txt | tail -1 | awk '{print $4}')"
for h in jamie ian; do
  awk -v h=$h 'NR==4{t0=$1;i0=$2;o0=$3;s0=$4} NR==10{t1=$1;i1=$2;o1=$3;s1=$4}
    END{dt=t1-t0; printf "%s in %.2f out %.2f GB/s oos %d | ", h,(i1-i0)*4/dt/1e9,(o1-o0)*4/dt/1e9,s1-s0}' $OUT/${h}_ctr.txt
done; echo
