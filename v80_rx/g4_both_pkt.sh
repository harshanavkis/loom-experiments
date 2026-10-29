#!/usr/bin/env bash
# G4 both directions on the rx4096 U280 image, lander's loom_switch counters diffed around each run
OUT=~/loom-experiments/v80_rx/g4_pkt; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
R=rose.dos.cit.tum.de
snap() { if [ "$1" = clara ]; then (cd $BD && sudo ./loom_csr 2>/dev/null); else ssh $R "cd $BD && sudo ./loom_csr 2>/dev/null"; fi; }
diffc() { paste <(echo "$1") <(echo "$2") | awk -F'\t' '{n=split($1,a,"  +"); split($2,b,"  +"); k=a[1]; v0=a[n]; v1=b[length(b)]; if (k ~ /MAX/) printf "  %-34s %s\n", k, v1; else if (k !~ /tx ctl/) printf "  %-34s %d\n", k, v1-v0}' | grep -E "rx move|rx starve|rx stall|rx fifo full|host out|wr wait local|rx packets|rx stores|rx write|rx at |rx beat|rq_wr lost|rx drop|ingress|shell:"; }
run() { # name lander server_host client_host client_dials port
  local s0 s1
  s0=$(snap $2)
  if [ "$2" = clara ]; then
    (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --port $6) > $OUT/server_$1.log 2>&1 &
    spid=$!; sleep 3
    ssh $R "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client $5 --reps 8 --port $6" > $OUT/client_$1.log 2>&1
  else
    ssh $R "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --port $6" > $OUT/server_$1.log 2>&1 &
    spid=$!; sleep 3
    (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client $5 --reps 8 --port $6) > $OUT/client_$1.log 2>&1
  fi
  wait $spid
  s1=$(snap $2)
  echo "== $1 (lands on $2): $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_$1.log $OUT/client_$1.log | tr '\n' ' ')"
  paste -d' ' <(grep -E "^(ok|FAIL) +copy" $OUT/client_$1.log | sed -E 's/.*copy ([0-9]+):.*fence after ([0-9.]+) us, ([0-9]+) words wrong; CE ([0-9]+) cycles/\1 \2 \3 \4/') <(grep "ingress:" $OUT/client_$1.log | sed -E 's/.*ingress: ([0-9]+) bursts, ([0-9]+) rdma packets.*/\2/') | awk '{printf "c%s %.2f pkts=%s bad=%s  ", $1, 16777216/$2/1e3, $5, $3} END {print ""}'
  diffc "$s0" "$s1"
}
run reverse_g4 clara clara rose 131.159.102.22 19520
run forward_g4 rose rose clara 131.159.102.21 19522
