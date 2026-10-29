#!/usr/bin/env bash
# Phase 1 (32 reads in flight) on amy + rose, from clara. Assumes both U280s
# already run ~/coyote-bitstreams/loom-switch-rd32 (flash_u280.sh, uwinwc driver)
# and both V80s loom-ce-get. Puts first (ack window 16, as before), then gets
# (window 128: 32 gets in flight = up to 64 answer packets on the server side).
#   run_rd32.sh OUTDIR
set -u
OUT=${1:?outdir}; mkdir -p $OUT
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
SW=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/sw/build
A=amy.dos.cit.tum.de; R=rose.dos.cit.tum.de; AIP=131.159.102.20
ns() { ssh -n $1 "sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_nstats" | grep -E "^(ROCE TX pkgs|PSN drop cnt|Retrans cnt):" | tr '\n' ' '; }
step() { echo; echo "=== $* ($(date -u +%H:%M:%S))"; }

step "health"
for h in $A $R; do echo "$h: $(ssh -n $h 'uptime; lsmod | grep -c coyote; sudo dmesg | grep -ciE "BUG|Oops|AER"') | $(ns $h)"; done

step "puts: ce_local on rose (self, host, V80->U280->host, V80 HBM) and amy (V80->U280->host)"
for m in "--self" "--host" "" "--land-v80"; do
    echo "-- rose ce_local $m"; ssh -n $R "cd $CE && sudo timeout 240 $NUMA -N 1 -m 1 ./ce_local $m 16777216 3" 2>&1 | grep -E '^(ok|FAIL)|PASS|FAIL' | cut -c1-170
done
echo "-- amy ce_local"; ssh -n $A "cd $CE && sudo timeout 240 $NUMA -N 1 -m 1 ./ce_local 16777216 3" 2>&1 | grep -E '^(ok|FAIL)|PASS|FAIL' | cut -c1-170
for h in $A $R; do echo "-- $h uwin_probe"; ssh -n $h "cd $SW && sudo timeout 120 $NUMA -N 1 -m 1 ./uwin_probe 1048576 256" 2>&1 | grep -E 'bulk|PASS|FAIL' | cut -c1-170; done

step "puts: loom_pair rose<->amy (both ways, one way each)"
P=/home/harshanavkis/loom-experiments/bidir/loom_pair.sh
OUT=$OUT/pair_bidir PORT=18710 bash $P rose amy 2>&1 | grep -E 'counters|^ok|FAIL' | cut -c1-175
OUT=$OUT/pair_rose2amy PORT=18714 SX="--no-send" bash $P rose amy 2>&1 | grep -E 'counters|landed at peer|FAIL' | cut -c1-175
OUT=$OUT/pair_amy2rose PORT=18718 CX="--no-send" bash $P rose amy 2>&1 | grep -E 'counters|landed .* after|FAIL' | cut -c1-175

step "gets, no network: rose ce_get --local at max read request 512 and 4096"
ssh -n $R "cd $CE && sudo timeout 240 $NUMA -N 1 -m 1 ./ce_get --local --reps 2" 2>&1 | grep -E '^(ok|FAIL)|PASS|FAIL' | awk 'NR%2==1 || /PASS|FAIL/' | cut -c1-175
ssh -n $R "sudo setpci -s c1:00.0 CAP_EXP+08.w=5000:7000; cd $CE && sudo timeout 240 $NUMA -N 1 -m 1 ./ce_get --local --reps 2; sudo setpci -s c1:00.0 CAP_EXP+08.w=2000:7000; echo devctl \$(sudo setpci -s c1:00.0 CAP_EXP+08.w)" 2>&1 | grep -E '^(ok|FAIL)|PASS|FAIL|devctl' | awk 'NR%2==1 || /PASS|FAIL|devctl/' | cut -c1-175

step "gets over the network: amy get_bench --server, rose ce_get --client (window 128)"
a0=$(ns $A); r0=$(ns $R)
ssh -n $A "cd $SW && sudo timeout 400 $NUMA -N 1 -m 1 ./get_bench --server --port 18721 --window 128" > $OUT/ceget_server.log 2>&1 & sp=$!
sleep 4
ssh -n $R "cd $CE && sudo timeout 380 $NUMA -N 1 -m 1 ./ce_get --client $AIP --port 18721 --window 128 --reps 3" > $OUT/ceget_client.log 2>&1
wait $sp
grep -E '^(ok|FAIL)|PASS|FAIL|window' $OUT/ceget_client.log | awk '/window/ || NR%3==2 || /PASS|FAIL/' | cut -c1-185
grep -E 'responder|window|DONE' $OUT/ceget_server.log | cut -c1-200
echo "amy before/after: $a0 / $(ns $A)"; echo "rose before/after: $r0 / $(ns $R)"

step "gets from the CPU: amy get_bench --server, rose get_bench --client (latency, bulk, parallel to 32 threads)"
ssh -n $A "cd $SW && sudo timeout 600 $NUMA -N 1 -m 1 ./get_bench --server --port 18725 --window 128" > $OUT/getbench_server.log 2>&1 & sp=$!
sleep 4
ssh -n $R "cd $SW && sudo timeout 580 $NUMA -N 1 -m 1 ./get_bench --client $AIP --port 18725 --window 128" > $OUT/getbench_client.log 2>&1
wait $sp
grep -vE '^\s*$' $OUT/getbench_client.log | grep -E 'latency|bulk|parallel|threads|median|PASS|FAIL|error|window' | cut -c1-185 | head -40
grep -E 'responder|DONE' $OUT/getbench_server.log | cut -c1-200

step "health after"
for h in $A $R; do echo "$h: $(ssh -n $h 'uptime; sudo dmesg | grep -ciE "BUG|Oops|AER"') | $(ns $h)"; done
