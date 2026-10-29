#!/usr/bin/env bash
# Read coalescer (Coyote 672fd313, loom-switch-coalesce) from clara. rose's
# U280 runs the coalescer (the reading side: loom_read); amy's U280 may stay on
# loom-switch-rd32 (the answering side, loom_rx / loom_rd, is unchanged). Both
# V80s on loom-ce-get. No ce_local (the driver's gup oops trigger, 04:51).
# Gets first (what changed), then the put regression.
#   run_coalesce.sh OUTDIR
set -u
OUT=${1:?outdir}; mkdir -p $OUT
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
SW=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
A=amy.dos.cit.tum.de; R=rose.dos.cit.tum.de; AIP=131.159.102.20
ns() { ssh -n $1 "sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats" | grep -E "^(ROCE TX pkgs|PSN drop cnt|Retrans cnt):" | tr '\n' ' '; }
step() { echo; echo "=== $* ($(date -u +%H:%M:%S))"; }

step "health"
for h in $A $R; do echo "$h: $(ssh -n $h 'uptime; lsmod | grep -c coyote; sudo dmesg | grep -ciE "BUG|Oops"') | $(ns $h)"; done

step "gets, no network: rose ce_get --local (reads where no window is bound, answered on the card)"
ssh -n $R "cd $CE && sudo timeout 240 $NUMA -N 1 -m 1 ./ce_get --local --reps 2" > $OUT/local_gets.log 2>&1
grep -E '^(ok|FAIL)|PASS|FAIL' $OUT/local_gets.log | awk 'NR%2==1 || /PASS|FAIL/' | cut -c1-175

step "gets over the network: amy get_bench --server, rose ce_get --client (window 128)"
a0=$(ns $A); r0=$(ns $R)
ssh -n $A "cd $SW && sudo timeout 400 $NUMA -N 1 -m 1 ./get_bench --server --port 18741 --window 128" > $OUT/net_ceget_server.log 2>&1 & sp=$!
sleep 4
ssh -n $R "cd $CE && sudo timeout 380 $NUMA -N 1 -m 1 ./ce_get --client $AIP --port 18741 --window 128 --reps 3" > $OUT/net_ceget_client.log 2>&1
wait $sp
grep -E '^(ok|FAIL)|PASS|FAIL|window' $OUT/net_ceget_client.log | awk '/window/ || NR%3==2 || /PASS|FAIL/' | cut -c1-185
grep -E 'responder|DONE' $OUT/net_ceget_server.log | cut -c1-200
reads=$(grep -E '^(ok|FAIL) +get' $OUT/net_ceget_client.log | sed -E 's/.*U280 ([0-9]+) reads.*/\1/' | awk '{s+=$1} END {print s}')
reqs=$(grep -oE 'requests [0-9]+' $OUT/net_ceget_server.log | awk '{print $2}')
echo "reads (rose) $reads, get requests answered (amy) $reqs, reads per get $(awk -v a=$reads -v b=$reqs 'BEGIN { if (b) printf "%.1f", a / b }')"
echo "amy before/after: $a0 / $(ns $A)"; echo "rose before/after: $r0 / $(ns $R)"

step "gets from the CPU: amy get_bench --server, rose get_bench --client (latency, bulk, parallel to 32 threads)"
ssh -n $A "cd $SW && sudo timeout 600 $NUMA -N 1 -m 1 ./get_bench --server --port 18745 --window 128" > $OUT/cpu_get_server.log 2>&1 & sp=$!
sleep 4
ssh -n $R "cd $SW && sudo timeout 580 $NUMA -N 1 -m 1 ./get_bench --client $AIP --port 18745 --window 128" > $OUT/cpu_get_client.log 2>&1
wait $sp
grep -vE '^\s*$' $OUT/cpu_get_client.log | grep -E 'latency|bulk|parallel|threads|median|PASS|FAIL|error|window' | cut -c1-185 | head -40
grep -E 'responder|DONE' $OUT/cpu_get_server.log | cut -c1-200

step "puts: rose uwin_probe, loom_pair rose<->amy (both ways, one way each)"
ssh -n $R "cd $SW && sudo timeout 120 $NUMA -N 1 -m 1 ./uwin_probe 1048576 256" 2>&1 | grep -E 'bulk|PASS|FAIL' | cut -c1-170
P=/home/harshanavkis/loom-experiments/bidir/loom_pair.sh
OUT=$OUT/pair_bidir PORT=18750 bash $P rose amy 2>&1 | grep -E 'counters|^ok|FAIL' | cut -c1-175
OUT=$OUT/pair_rose2amy PORT=18754 SX="--no-send" bash $P rose amy 2>&1 | grep -E 'counters|landed at peer|FAIL' | cut -c1-175
OUT=$OUT/pair_amy2rose PORT=18758 CX="--no-send" bash $P rose amy 2>&1 | grep -E 'counters|landed .* after|FAIL' | cut -c1-175

step "health after"
for h in $A $R; do echo "$h: $(ssh -n $h 'uptime; sudo dmesg | grep -ciE "BUG|Oops"') | $(ns $h)"; done
