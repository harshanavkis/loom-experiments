#!/usr/bin/env bash
# Reverse G6 into clara's V80: the server's fence poll through the V80 window, every 0 / 50 / 500 us
OUT=~/loom-experiments/v80_rx/reverse_g6_poll; mkdir -p $OUT
BD=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
NUMA=/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl
P=19500
csr() { (cd $BD && sudo ./loom_csr 2>/dev/null) | awk -F'  +' '/rx stall \(host|rx stall MAX|rx fifo full MAX|rx move/ {printf "%s=%s ", $1, $2}'; }
for poll in 0 50 500; do
  echo "before: $(csr)"
  (cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --server --size 16777216 --land-v80 --poll-us $poll --port $P) > $OUT/server_p$poll.log 2>&1 &
  spid=$!; sleep 3
  ssh rose.dos.cit.tum.de "cd $BD && sudo timeout 90 $NUMA -N 1 -m 1 ./ce_remote --client 131.159.102.22 --reps 8 --port $P" > $OUT/client_p$poll.log 2>&1
  wait $spid
  echo "after:  $(csr)"
  echo "== poll $poll us: $(grep -h 'G4 PASS\|G4 FAIL' $OUT/server_p$poll.log $OUT/client_p$poll.log | tr '\n' ' ')"
  paste -d' ' <(grep -E "^(ok|FAIL) +copy" $OUT/client_p$poll.log | sed -E 's/.*copy ([0-9]+):.*fence after ([0-9.]+) us, ([0-9]+) words wrong; CE ([0-9]+) cycles/\1 \2 \3 \4/') <(grep "ingress:" $OUT/client_p$poll.log | sed -E 's/.*ingress: ([0-9]+) bursts, ([0-9]+) rdma packets.*/\2/') | awk '{printf "c%s %.2f/CE %.2f pkts=%s bad=%s  ", $1, 16777216/$2/1e3, 16777216/($4*4e-9)/1e9, $5, $3} END {print ""}'
  P=$((P+2))
done
