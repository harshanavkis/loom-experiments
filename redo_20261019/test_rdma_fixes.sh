#!/usr/bin/env bash
# 2026-10-19 steps 1+2 on the RDMA image (U280_RDMA, V80s keep loom-ce-rawin):
#  1a landing_client/land_server --wait 1 --ack 1 (sender waits for completions + the receiver's write-back ack)
#  1b completions written back: rdma_pingpong (CPU path, V80 source), rdma_dispatch, bidir_rdma (--wait --ack), rdma_coll
#  2a rdma_coll every collective at 4 KiB and 64 KiB (64 KiB failed 10-11), WINDOW read-ahead
#  2b abort test: rank 0 ag vs rank 1 bc -> both time out in run 0 -> both must ABORT their program, no V80 page fault
#  then dmesg on both hosts and one more rdma_coll ag 4096 (drivers alive)
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
OUT=$R/$(date -u +%Y%m%d_%H%M)_test_rdma_fixes; mkdir -p $OUT; echo "out $OUT"
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 90 amy rose || exit 1
md5sum $T/landing_client $T/land_server $T/rdma_pingpong $T/rdma_dispatch $T/bidir_rdma $T/rdma_coll | tee $OUT/binaries.md5
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh "$1" "$2" amy rose > $OUT/setup_$3.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup_$3.log)" = 2 ] && { grep '^SETUP' $OUT/setup_$3.log; return 0; }
    grep -E '^SETUP|FAILED' $OUT/setup_$3.log; cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log; done; return 1; }
dm() { for h in amy rose; do echo "dmesg $h: $(on $h 'sudo dmesg | grep -ciE "pfault_handler|Oops|BUG:|NULL pointer"') fault/oops lines; D-state: $(on $h 'ps -eo stat,comm | grep -c "^D"')"; done; }
echo "=== setup RDMA image ($(date -u +%T))"; setup $U280_RDMA - rdma || { echo "TEST: setup failed"; exit 1; }
dm | tee $OUT/dmesg_before.txt
on amy "sudo dmesg | wc -l" > $OUT/dmesg_lines_amy.txt; on rose "sudo dmesg | wc -l" > $OUT/dmesg_lines_rose.txt
PORT=22100
pair() {   # label, server cmd (amy), client cmd (rose), server timeout
    PORT=$((PORT + 2)); local L=$OUT/$1
    on amy "cd $T && sudo stdbuf -oL timeout ${4:-120} $N $2 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo stdbuf -oL timeout $(( ${4:-120} - 10 )) $N $3 --port $PORT" > $L.client.log 2>&1
    wait $sp
}
echo "=== 1a E1 tools with ack ($(date -u +%T))"
for c in "v80 v80 4096" "v80 host 4096" "host host 4096" "host v80 4096" "v80 v80 67108864" "v80 host 67108864"; do
    set -- $c; src=$1 dst=$2 msg=$3; sz=$((msg * 1024)); [ $sz -gt 67108864 ] && sz=67108864
    sf="--ack"; [ $dst = v80 ] && sf="$sf --land-v80 --trace"
    cf="--plain 1 --wait 1 --ack 1 --contig 0"; [ $src = v80 ] && cf="$cf --src-v80 1 --read-ahead 6"
    pair e1_${src}_${dst}_$msg "./land_server --size $sz --msg $msg --reps 3 $sf" "./landing_client 131.159.102.20 --size $sz --msg $msg --reps 3 --gap-ms 50 $cf"
    L=$OUT/e1_${src}_${dst}_$msg
    echo "$src -> $dst $msg: landed $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| acked $(sed -nE 's/^(ok|FAIL) +run [0-9]+: .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| $(grep -hE 'WRITEs posted|acks posted' $L.client.log $L.server.log | tr '\n' ' ')| $(grep -hoE 'LAND SERVER (PASS|FAIL)|LANDING CLIENT (DONE|FAIL)' $L.server.log $L.client.log | tr '\n' ' ')"
done
echo "=== 1b completions written back ($(date -u +%T))"
pair pp_cpu_4096 "./rdma_pingpong --server --size 4096 --chunk 64 --sq 32 --rounds 300" "./rdma_pingpong --client 131.159.102.20 --size 4096 --chunk 64 --sq 32 --rounds 300"
pair pp_v80_4096 "./rdma_pingpong --server --size 4096 --src-v80 --read-ahead 6 --rounds 300" "./rdma_pingpong --client 131.159.102.20 --size 4096 --src-v80 --read-ahead 6 --rounds 300"
for l in pp_cpu_4096 pp_v80_4096; do echo "$l: $(grep -hE '^one-way|posted' $OUT/$l.client.log $OUT/$l.server.log | tr '\n' ' ') $(grep -hoE 'PINGPONG (PASS|FAIL)' $OUT/$l.*.log | tr '\n' ' ')"; done
# rdma_dispatch: the client (sender) is amy as in E4: run it reversed here (server = rose)
PORT=$((PORT + 2)); L=$OUT/disp_t16_v80
on rose "cd $T && sudo stdbuf -oL timeout 120 $N ./rdma_dispatch --server --tokens 16 --H 7168 --runs 3 --port $PORT" > $L.server.log 2>&1 & sp=$!; sleep 3
on amy "cd $T && sudo stdbuf -oL timeout 110 $N ./rdma_dispatch --client 131.159.102.21 --tokens 16 --H 7168 --runs 3 --read-ahead 6 --port $PORT" > $L.client.log 2>&1; wait $sp
echo "dispatch 16 V80: $(grep -hE '^dispatch|completions written back|V80 source' $L.client.log | tr '\n' ' ') $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.*.log | tr '\n' ' ')"
pair bidir_v80_16M "./bidir_rdma --server --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --src-v80 1 --read-ahead 6 --wait 1 --ack 1" "./bidir_rdma --client 131.159.102.20 --size 16777216 --msg 16777216 --reps 3 --gap-ms 50 --src-v80 1 --read-ahead 6 --wait 1 --ack 1"
echo "bidir: $(grep -hE '^(ok|FAIL) +(run|out run)|written back|BIDIR' $OUT/bidir_v80_16M.*.log | cut -c1-200 | tr '\n' '|')"
echo "=== 2a rdma_coll, WINDOW ($(date -u +%T))"
for coll in ag a2a rs ar_ring ar_direct bc; do for S in 4096 65536; do
    pair coll_${coll}_$S "./rdma_coll --server --coll $coll --size $S --runs 3 --read-ahead 6" "./rdma_coll --client 131.159.102.20 --coll $coll --size $S --runs 3 --read-ahead 6" 180
    L=$OUT/coll_${coll}_$S
    echo "$coll $S: $(grep -hE 'us per collective|words wrong|FAIL run|written back' $L.server.log $L.client.log | cut -c1-160 | tr '\n' '|') $(grep -hoE 'RDMA COLL (PASS|FAIL)' $L.*.log | tr '\n' ' ')"
done; done
dm | tee $OUT/dmesg_after_coll.txt
echo "=== 2b abort test: rank 0 ag, rank 1 bc ($(date -u +%T))"
pair abort_test "./rdma_coll --server --coll ag --size 4096 --runs 2 --iters 5" "./rdma_coll --client 131.159.102.20 --coll bc --size 4096 --runs 2 --iters 5" 120
echo "abort: $(grep -hE 'FAIL run|engine|words wrong|RDMA COLL' $OUT/abort_test.*.log | cut -c1-200 | tr '\n' '|')"
sleep 5; dm | tee $OUT/dmesg_after_abort.txt
for h in amy rose; do on $h "sudo dmesg | tail -n 40" > $OUT/dmesg_tail_$h.txt; done
pair coll_ag_4096_after "./rdma_coll --server --coll ag --size 4096 --runs 3 --read-ahead 6" "./rdma_coll --client 131.159.102.20 --coll ag --size 4096 --runs 3 --read-ahead 6" 120
echo "ag 4096 after the abort: $(grep -hoE 'RDMA COLL (PASS|FAIL)' $OUT/coll_ag_4096_after.*.log | tr '\n' ' ')"
echo "TEST_RDMA_FIXES: done $(date -Is) $OUT"
