#!/usr/bin/env bash
# get_bench between two U280s: server on $SRV (default rose), client on $CLI
# (default amy). Logs to ~/loom-experiments/get/<TAG>_{client,server}.log.
#   [SRV=amy CLI=rose] run_get.sh TAG [extra get_bench args for both sides, e.g. --reps 200]
set -u
TAG=$1; shift
D=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
L=/home/harshanavkis/loom-experiments/get
declare -A PUBIP=([amy]=131.159.102.20 [rose]=131.159.102.21 [clara]=131.159.102.22)
SRV=${SRV:-rose}; CLI=${CLI:-amy}
A=$CLI.dos.cit.tum.de; R=$SRV.dos.cit.tum.de
ns() { grep -E "^(Retrans cnt|PSN drop cnt|STRM down|ROCE TX pkgs):" | awk -F: '{printf "%s ", $2}'; }
a0=$(ssh -n $A "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); r0=$(ssh -n $R "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
ssh -n $R "cd $D && sudo timeout 180 stdbuf -oL -eL $NUMA -N 1 -m 1 ./get_bench --server $*" > $L/${TAG}_server.log 2>&1 & sp=$!
sleep 4
ssh -n $A "cd $D && sudo timeout 170 stdbuf -oL -eL $NUMA -N 1 -m 1 ./get_bench --client ${PUBIP[$SRV]} $*" > $L/${TAG}_client.log 2>&1
wait $sp
a1=$(ssh -n $A "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns); r1=$(ssh -n $R "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | ns)
read -r at0 ap0 ar0 as0 <<< "$a0"; read -r at1 ap1 ar1 as1 <<< "$a1"
read -r rt0 rp0 rr0 rs0 <<< "$r0"; read -r rt1 rp1 rr1 rs1 <<< "$r1"
grep -vE '^(Queue pair|Local|Remote|Client registered|Server registered|Successfully closed|ERROR: Failed to send close)' $L/${TAG}_client.log
grep -E '^server: responder' $L/${TAG}_server.log
echo "client $CLI sent $((at1-at0)) pkts, retrans $((ar1-ar0)), PSN drops $((ap1-ap0)), stream down $((as1-as0)); server $SRV sent $((rt1-rt0)), retrans $((rr1-rr0)), PSN drops $((rp1-rp0)), stream down $((rs1-rs0))"
