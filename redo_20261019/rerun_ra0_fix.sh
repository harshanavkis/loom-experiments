#!/usr/bin/env bash
# 2026-10-19: the 16 "ra0" points that ran with WINDOW left on (bidir_rdma set it, nothing reset it): rerun with every tool
# now switching all modes off first. Old logs kept as *.wasra6.log. RDMA image, then the standard images back.
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp; D=$R/20261019_0839_rdma_session; E=/home/harshanavkis/loom-experiments/e1/20261019_0842_samedata_rdma_ack
pick() { local s; for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || exit 1; source $C/scripts/fpga/hosthog_loom.sh; hog_claim 90 amy rose || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"; PORT=27100
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { local try; for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh $1 - amy rose > $R/setup_rerun_$2.log 2>&1
    [ "$(grep -c '^SETUP OK' $R/setup_rerun_$2.log)" = 2 ] && { grep '^SETUP' $R/setup_rerun_$2.log; return 0; }; done; return 1; }
aside() { for f in "$@"; do [ -f $f ] && mv $f ${f%.log}.wasra6.log; done; }
echo "=== RDMA setup $(date +%T)"; setup $U280_RDMA rdma || { echo "RERUN: setup failed"; exit 1; }
md5sum $T/landing_client $T/rdma_dispatch $T/rdma_coll
echo "=== E1 v80 -> v80 4096 ra0"
L=$E/v80_to_v80_4096_ra0; aside $L.server.log $L.client.log; PORT=$((PORT+2))
on amy "cd $T && sudo timeout 120 $N ./land_server --size 4194304 --msg 4096 --reps 10 --port $PORT --land-v80 --trace --ack" > $L.server.log 2>&1 & sp=$!; sleep 3
on rose "cd $T && sudo timeout 100 $N ./landing_client 131.159.102.20 --size 4194304 --msg 4096 --reps 10 --gap-ms 50 --port $PORT --plain 1 --contig 0 --wait 1 --ack 1 --src-v80 1 --read-ahead 0 --pace-ns 0" > $L.client.log 2>&1; wait $sp
echo "e1 v80->v80 4096 ra0: $(grep -h 'read-ahead' $L.client.log | cut -c1-140) | landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| acked $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| $(grep -ho 'LAND SERVER [A-Z]*' $L.server.log)"
echo "=== E4 V80 ra0"
for mode in ordered flush; do for p in dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336; do
    IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; mf=""; [ $mode = flush ] && mf="--flush"
    PORT=$((PORT + 2)); L=$D/e4_${op}_t${tok}_v80_ra0_$mode; aside $L.server.log $L.client.log
    on rose "cd $T && sudo timeout 300 $N ./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.server.log 2>&1 & sp=$!; sleep 3
    on amy "cd $T && sudo timeout 290 $N ./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT --read-ahead 0 $mf" > $L.client.log 2>&1; wait $sp
    echo "e4 $op $tok ra0 $mode: $(grep -h 'V80 source' $L.client.log | cut -c1-110) | $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log | sed -E 's/.*\): //' | cut -c1-150) $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
    grep -q 'RDMA DISPATCH PASS' $L.client.log && grep -q 'RDMA DISPATCH PASS' $L.server.log || setup $U280_RDMA after_e4_$op$tok$mode
done; done
echo "=== E5 ag 4096 ra0"
L=$D/e5_rdma_ag_4096_ra0; aside $L.r0.log $L.r1.log; PORT=$((PORT+2))
on amy "cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_coll --server --coll ag --size 4096 --runs 6 --read-ahead 0 --port $PORT" > $L.r0.log 2>&1 & sp=$!; sleep 4
on rose "cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_coll --client 131.159.102.20 --coll ag --size 4096 --runs 6 --read-ahead 0 --port $PORT" > $L.r1.log 2>&1; wait $sp
echo "e5 ag 4096 ra0: $(grep -h 'read-ahead' $L.r0.log $L.r1.log | cut -c1-90 | tr '\n' ' ')| $(grep -hE '^server ag' $L.r0.log | sed -E 's/.*\): //') $(grep -hoE 'RDMA COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
echo "=== standard images back $(date +%T)"; setup $U280_LOOM std || echo "RERUN: standard setup failed"
for h in amy rose; do echo "$h: $(on $h "sudo dmesg | grep -ciE 'pfault_handler|Oops|BUG:|NULL pointer'") fault lines"; done
echo "RERUN RA0: done $(date -Is)"
