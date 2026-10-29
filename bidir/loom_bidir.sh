#!/usr/bin/env bash
# ce_remote --bidir on loom_switch: server on rose, client on clara; V80 copy engines -> the peer's host memory.
# OUT, PORT, SX, CX (extra args, e.g. --no-send) from the environment; prints per-copy lines and both hosts' RoCE counter deltas.
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
mkdir -p $OUT
ns() { grep -E "^(Retrans cnt|PSN drop cnt|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
c0=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats | ns); r0=$(ssh -n rose.dos.cit.tum.de "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
ssh -n rose.dos.cit.tum.de "cd $BD && sudo timeout 120 $NUMA -N 1 -m 1 ./ce_remote --bidir-server --size 16777216 --reps 8 --port $PORT $SX" > $OUT/server.log 2>&1 &
spid=$!; sleep 3
(cd $BD && sudo timeout 120 $NUMA -N 1 -m 1 ./ce_remote --bidir-client 131.159.102.21 --size 16777216 --reps 8 --port $PORT $CX) > $OUT/client.log 2>&1
wait $spid
c1=$(sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats | ns); r1=$(ssh -n rose.dos.cit.tum.de "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | ns)
read -r ct0 cp0 cr0 <<< "$c0"; read -r ct1 cp1 cr1 <<< "$c1"; read -r rt0 rp0 rr0 <<< "$r0"; read -r rt1 rp1 rr1 <<< "$r1"
echo "  counters: clara sent $((ct1-ct0)) RoCE pkts, retrans $((cr1-cr0)), PSN drops $((cp1-cp0)); rose sent $((rt1-rt0)), retrans $((rr1-rr0)), PSN drops $((rp1-rp0))"
for s in client server; do echo "  -- $s ($( [ $s = client ] && echo clara || echo rose ))"; grep -E '^(ok|FAIL) +copy' $OUT/$s.log | sed -E 's/out: CE [0-9]+ cycles \(([0-9.]+) GB\/s\), peer saw it after [0-9.]+ us \(([0-9.]+) GB\/s\)/out landed at peer \2 GB\/s (CE \1)/' | cut -c1-170; done
