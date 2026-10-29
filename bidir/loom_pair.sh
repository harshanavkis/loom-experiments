#!/usr/bin/env bash
# ce_remote --bidir on loom_switch between any two hosts with a V80 + U280:
# server on SRV, client on CLI (both over ssh, pinned to node 1); V80 copy
# engines -> the peer's host memory. OUT, PORT (uses PORT and PORT+1), SX,
# CX (extra args, e.g. --no-send) from the environment; prints per-copy lines
# and both hosts' RoCE counter deltas.
#   OUT=dir PORT=n SX=".." CX=".." loom_pair.sh CLI SRV
set -u
CLI=$1; SRV=$2
declare -A PUBIP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
C=$CLI.dos.cit.tum.de; S=$SRV.dos.cit.tum.de
mkdir -p $OUT
ns() { grep -E "^(Retrans cnt|PSN drop cnt|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
c0=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); s0=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
ssh -n $S "cd $BD && sudo timeout 120 $NUMA -N 1 -m 1 ./ce_remote --bidir-server --size 16777216 --reps 8 --port $PORT ${SX:-}" > $OUT/server.log 2>&1 & sp=$!
sleep 3
ssh -n $C "cd $BD && sudo timeout 120 $NUMA -N 1 -m 1 ./ce_remote --bidir-client ${PUBIP[$SRV]} --size 16777216 --reps 8 --port $PORT ${CX:-}" > $OUT/client.log 2>&1
wait $sp
c1=$(ssh -n $C "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); s1=$(ssh -n $S "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
read -r ct0 cp0 cr0 <<< "$c0"; read -r ct1 cp1 cr1 <<< "$c1"; read -r st0 sp0 sr0 <<< "$s0"; read -r st1 sp1 sr1 <<< "$s1"
echo "  counters: $CLI sent $((ct1-ct0)) RoCE pkts, retrans $((cr1-cr0)), PSN drops $((cp1-cp0)); $SRV sent $((st1-st0)), retrans $((sr1-sr0)), PSN drops $((sp1-sp0))"
for s in client server; do
    h=$([ $s = client ] && echo $CLI || echo $SRV)
    echo "  -- $s ($h)"
    grep -E '^(ok|FAIL) +copy' $OUT/$s.log | sed -E 's/out: CE [0-9]+ cycles \(([0-9.]+) GB\/s\), peer saw it after [0-9.]+ us \(([0-9.]+) GB\/s\)/out landed at peer \2 GB\/s (CE \1)/' | cut -c1-170
done
