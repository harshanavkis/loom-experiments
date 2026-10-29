#!/usr/bin/env bash
# 2026-10-19 RDMA session (U280_RDMA = perf_rdma-qdma on both U280s; V80s keep loom-ce-rawin, set up with '-').
# Every V80-source point runs with read-ahead NONE (0) and WINDOW (6); every sender waits for its ACK.
#   E4  rdma_dispatch amy -> rose host memory: 7 points x {V80 ra0, V80 ra6, host} x {ordered, flush}, 22 runs (1 warm-up)
#   E2  rdma_pingpong --chunk 64 --sq 32 host -> host (CPU path), 0 B .. 64 KiB, 4100 rounds (4000 counted)
#   E1  run_e1_rdma_20261015.sh ACK=1 CONTIGS=0 MAXMSGS=1024 RAS="0 6" SRCS="v80 host" DSTS="v80 host", REPS 10
#   E1b bidir_rdma --src-v80 1 16 MiB writes (as Loom's bidir: 16 MiB copies V80 -> peer host), --wait 1 --ack 1,
#       both / amy only / rose only, ra 0 and 6, 10 reps
#   E5  rdma_coll ag a2a rs ar_ring ar_direct bc x 4 KiB .. 16 MiB x ra {0,6}, 6 runs (1 warm-up)
# A failed point is followed by a fresh RDMA setup (a lost write wedges the RoCE stack).
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; source /home/harshanavkis/loom-experiments/images.sh
T=/home/harshanavkis/loom-experiments/perf_rdma_landing/build_hp
OUT=$R/$(date -u +%Y%m%d_%H%M)_rdma_session; mkdir -p $OUT; echo "out $OUT"
pick() { for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 240 amy rose || exit 1
md5sum $T/landing_client $T/land_server $T/rdma_pingpong $T/rdma_dispatch $T/bidir_rdma $T/rdma_coll $U280_RDMA $V80_LOOM | tee $OUT/binaries.md5
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh "$1" "$2" amy rose > $OUT/setup_$3.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup_$3.log)" = 2 ] && { grep '^SETUP' $OUT/setup_$3.log; return 0; }
    grep -E '^SETUP|FAILED' $OUT/setup_$3.log; cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log; done; return 1; }
resetup() { echo "   -> fresh RDMA setup after $1"; setup $U280_RDMA - after_$1 || { echo "RDMA SESSION: setup failed"; exit 1; }; }
dm() { for h in amy rose; do echo "dmesg $h: $(on $h 'sudo dmesg | grep -ciE "pfault_handler|Oops|BUG:|NULL pointer"') fault/oops lines, D-state $(on $h 'ps -eo stat,comm | grep -c "^D"')"; done; }
if [ -z "${SKIP_SETUP:-}" ]; then echo "=== setup ($(date -u +%T))"; setup $U280_RDMA - rdma || { echo "RDMA SESSION: setup failed"; exit 1; }; fi
PORT=23100
[[ "${PARTS:-E4 E2 E1 BI E5}" == *E4* ]] && {
echo "=== E4 rdma_dispatch ($(date -u +%T))"
POINTS="dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336"
for src in v80:0 v80:6 host:-; do for mode in ordered flush; do for p in $POINTS; do
    IFS=: read -r op tok H <<< "$p"; IFS=: read -r s ra <<< "$src"; cb=""; [ $op = combine ] && cb="--combine"
    sf=""; [ $s = host ] && sf="--src-host"; [ $s = v80 ] && sf="--read-ahead $ra"; mf=""; [ $mode = flush ] && mf="--flush"
    PORT=$((PORT + 2)); L=$OUT/e4_${op}_t${tok}_${s}$([ $s = v80 ] && echo _ra$ra)_$mode
    on rose "cd $T && sudo timeout 300 $N ./rdma_dispatch --server --tokens $tok --H $H $cb --runs 22 --port $PORT $([ $s = host ] && echo --src-host)" > $L.server.log 2>&1 & sp=$!
    sleep 3
    on amy "cd $T && sudo timeout 290 $N ./rdma_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT $sf $mf" > $L.client.log 2>&1
    wait $sp
    echo "e4 $op $tok $s$([ $s = v80 ] && echo " ra$ra") $mode: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log | cut -c1-230) $(grep -hoE 'RDMA DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
    grep -q 'RDMA DISPATCH PASS' $L.client.log && grep -q 'RDMA DISPATCH PASS' $L.server.log || resetup $(basename $L)
done; done; done
}
[[ "${PARTS:-E4 E2 E1 BI E5}" == *E2* ]] && {
echo "=== E2 rdma_pingpong CPU path --chunk 64 --sq 32 ($(date -u +%T))"
for size in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2)); L=$OUT/e2_rdma_chunk64_sq32_$size
    on amy "cd $T && sudo timeout 300 $N ./rdma_pingpong --server --port $PORT --size $size --chunk 64 --sq 32 --rounds 4100" > $L.srv.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo timeout 290 $N ./rdma_pingpong --client 131.159.102.20 --port $PORT --size $size --chunk 64 --sq 32 --rounds 4100 --out /tmp/e2_rdma_$size.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/e2_rdma_$size.txt" > $L.oneway_ns.txt
    echo "e2 rdma $size: $(grep -hE '^one-way' $L.cli.log | cut -c1-200) | $(grep -hE 'posted' $L.cli.log $L.srv.log | cut -c1-120 | tr '\n' ' ')| $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
    grep -q 'RDMA PINGPONG PASS' $L.cli.log && grep -q 'RDMA PINGPONG PASS' $L.srv.log || resetup $(basename $L)
done
}
[[ "${PARTS:-E4 E2 E1 BI E5}" == *E1* ]] && {
echo "=== E1 same data, ack ($(date -u +%T))"
pick; ACK=1 SKIP_SETUP=1 SKIP_BACK=1 SKIP_STEP7=1 RAS="0 6" CONTIGS=0 MAXMSGS=1024 SRCS="v80 host" DSTS="v80 host" \
    MSGS="4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864" REPS=10 V80_SETUP=- TAG=samedata_rdma_ack \
    bash /home/harshanavkis/loom-experiments/e1/run_e1_rdma_20261015.sh 2>&1 | tee $OUT/e1.log | grep -E -- "->|E1:"
}
[[ "${PARTS:-E4 E2 E1 BI E5}" == *BI* ]] && {
echo "=== E1 bidir ($(date -u +%T))"
for ra in 0 6; do for mode in both amy_only rose_only; do
    ss=1; cs=1; [ $mode = amy_only ] && cs=0; [ $mode = rose_only ] && ss=0
    PORT=$((PORT + 2)); L=$OUT/bidir_v80_ra${ra}_$mode
    for h in amy rose; do echo "$h before: $(on $h 'sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats' | grep -E '^(ROCE TX pkgs|ROCE RX pkgs|PSN drop cnt|Retrans cnt):' | tr '\n' ' ')"; done > $L.nstats.txt
    a="--size 16777216 --msg 16777216 --reps 10 --gap-ms 50 --src-v80 1 --read-ahead $ra --wait 1 --ack 1"
    on amy "cd $T && sudo stdbuf -oL timeout 120 $N ./bidir_rdma --server $a --send $ss --peer-sends $cs --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 3
    on rose "cd $T && sudo stdbuf -oL timeout 110 $N ./bidir_rdma --client 131.159.102.20 $a --send $cs --peer-sends $ss --port $PORT" > $L.client.log 2>&1
    wait $sp
    for h in amy rose; do echo "$h after: $(on $h 'sudo cat /sys/kernel/coyote_sysfs_0/cyt_attr_nstats' | grep -E '^(ROCE TX pkgs|ROCE RX pkgs|PSN drop cnt|Retrans cnt):' | tr '\n' ' ')"; done >> $L.nstats.txt
    echo "bidir ra$ra $mode: into amy $(sed -nE 's/^(ok|FAIL) +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| into rose $(sed -nE 's/^(ok|FAIL) +run [0-9]+: incoming .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| amy out acked $(sed -nE 's/^(ok|FAIL) +out run .* = ([0-9.]+) GB\/s.*/\2/p' $L.server.log | tr '\n' ' ')| rose out acked $(sed -nE 's/^(ok|FAIL) +out run .* = ([0-9.]+) GB\/s.*/\2/p' $L.client.log | tr '\n' ' ')| $(grep -hoE 'BIDIR (DONE|FAIL)' $L.*.log | tr '\n' ' ')"
    grep -q 'BIDIR DONE' $L.client.log && grep -q 'BIDIR DONE' $L.server.log || resetup $(basename $L)
done; done
}
[[ "${PARTS:-E4 E2 E1 BI E5}" == *E5* ]] && {
echo "=== E5 rdma_coll ($(date -u +%T))"
for c in ag a2a rs ar_ring ar_direct bc; do for s in 4096 65536 1048576 16777216; do for ra in 0 6; do
    PORT=$((PORT + 2)); L=$OUT/e5_rdma_${c}_${s}_ra$ra
    on amy "cd $T && sudo stdbuf -oL timeout 300 $N ./rdma_coll --server --coll $c --size $s --runs 6 --read-ahead $ra --port $PORT" > $L.r0.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $T && sudo stdbuf -oL timeout 290 $N ./rdma_coll --client 131.159.102.20 --coll $c --size $s --runs 6 --read-ahead $ra --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "e5 rdma $c $s ra$ra: $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hE 'FAIL run' $L.r0.log $L.r1.log | cut -c1-150 | tr '\n' ' ')$(grep -hoE 'RDMA COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
    if ! { grep -q 'RDMA COLL PASS' $L.r0.log && grep -q 'RDMA COLL PASS' $L.r1.log; }; then dm; resetup $(basename $L); fi
done; done; done
}
dm | tee $OUT/dmesg_end.txt
echo "RDMA SESSION: done $(date -Is) $OUT"
