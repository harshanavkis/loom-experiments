#!/usr/bin/env bash
# 2026-10-19 Loom session (U280_LOOM = loom-switch-qdma64, V80 = loom-ce-rawin kept from the morning setup ('-')).
#   E4  ce_dispatch --land-host amy -> rose host memory, 7 points, 22 runs (1 warm-up)
#   E2  ce_pingpong V80 <-> V80 (no --host; V80 stamps), 0 B .. 64 KiB, 11 runs x 400 rounds (4000 counted)
#   E2c uwin_pingpong CPU path host -> host, 0 B .. 64 KiB, 4100 rounds (4000 counted)
#   E5  ce_coll ag a2a rs ar_ring ar_direct bc x 4 KiB .. 16 MiB, 6 runs (1 warm-up)
#   E1  same data with the receiver's ack: ce_remote --prog --ack rose -> amy (V80 landing by W beats, or host),
#       min(64 MiB / m, 1024) copies of one m-byte V80 buffer a run, 10 runs
# Ends on the standard images (U280_LOOM + loom-ce-rawin).
C=/scratch/harshanavkis/loom-proj/Coyote; R=/home/harshanavkis/loom-experiments/redo_20261019; source /home/harshanavkis/loom-experiments/images.sh
CE=$C/examples/loom_ce/sw/build; SW=$C/examples/loom_switch/sw/build
OUT=$R/$(date -u +%Y%m%d_%H%M)_loom_session; mkdir -p $OUT; echo "out $OUT"
pick() { local s; for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; return 0; }; done; return 1; }
pick || { echo "no ssh agent"; exit 1; }
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 240 amy rose || exit 1
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
setup() { for try in 1 2; do pick; $C/scripts/fpga/setup_loom_hosts.sh "$1" "$2" amy rose > $OUT/setup_$3.log 2>&1
    [ "$(grep -c '^SETUP OK' $OUT/setup_$3.log)" = 2 ] && { grep '^SETUP' $OUT/setup_$3.log; return 0; }
    grep -E '^SETUP|FAILED' $OUT/setup_$3.log; cp $OUT/setup_$3.log $OUT/setup_$3.try$try.log; done; return 1; }
dm() { for h in amy rose; do echo "dmesg $h: $(on $h 'sudo dmesg | grep -ciE "pfault_handler|Oops|BUG:|NULL pointer"') fault/oops lines, D-state $(on $h 'ps -eo stat,comm | grep -c "^D"')"; done; }
if [ -z "${SKIP_SETUP:-}" ]; then echo "=== setup Loom ($(date -u +%T))"; setup $U280_LOOM - loom || { echo "LOOM SESSION: setup failed"; exit 1; }; fi
for d in $CE $SW; do (cd $d && nix-shell $C/shell.nix --run "cmake .. > /dev/null 2>&1 && make -j16 2>&1 | grep -E 'error|Built target' | tail -1") || { echo "build failed in $d"; exit 1; }
    for h in amy rose; do rsync -a $d/ $h.dos.cit.tum.de:$d/ || { echo "rsync $h failed"; exit 1; }; done; done
md5sum $CE/ce_dispatch $CE/ce_pingpong $CE/ce_coll $CE/ce_remote $SW/uwin_pingpong $U280_LOOM $V80_LOOM | tee $OUT/binaries.md5
(cd $C && git log --oneline -1 && git status --short | head) > $OUT/coyote_state.txt
PORT=24100
[[ "${PARTS:-E4 E2 E2C E5 E1}" == *E4* ]] && {
echo "=== E4 ce_dispatch ($(date -u +%T))"
for p in dispatch:0:7168 dispatch:1:7168 dispatch:16:7168 dispatch:128:7168 combine:1:14336 combine:16:14336 combine:128:14336; do
    IFS=: read -r op tok H <<< "$p"; cb=""; [ $op = combine ] && cb="--combine"; PORT=$((PORT + 2)); L=$OUT/e4_loom_${op}_t$tok
    on rose "cd $CE && sudo stdbuf -oL timeout 600 $N ./ce_dispatch --server --land-host --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on amy "cd $CE && sudo stdbuf -oL timeout 590 $N ./ce_dispatch --client 131.159.102.21 --tokens $tok --H $H $cb --runs 22 --port $PORT" > $L.client.log 2>&1
    wait $sp
    echo "e4 loom $op $tok: $(grep -hE '^(dispatch|combine) [0-9]+ tokens' $L.client.log | cut -c1-230) $(grep -hoE 'DISPATCH (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
done
}
[[ "${PARTS:-E4 E2 E2C E5 E1}" == *E2\ * || "${PARTS:-E4 E2 E2C E5 E1}" == *E2 ]] && {
echo "=== E2 ce_pingpong V80 <-> V80 ($(date -u +%T))"
for s in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2)); L=$OUT/e2_loom_v80_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_pingpong --server --port $PORT --size $s --runs 11" > $L.srv.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_pingpong --client 131.159.102.20 --port $PORT --size $s --runs 11 --out /tmp/e2_loom_v80_$s.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/e2_loom_v80_$s.txt" > $L.oneway_ns.txt
    echo "e2 loom v80 $s: $(grep -hE '^one-way' $L.cli.log | cut -c1-200) $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
done
}
[[ "${PARTS:-E4 E2 E2C E5 E1}" == *E2C* ]] && {
echo "=== E2 uwin_pingpong CPU path ($(date -u +%T))"
for s in 0 64 256 1024 4096 16384 65536; do
    PORT=$((PORT + 2)); L=$OUT/e2_loom_cpu_$s
    on amy "cd $SW && sudo stdbuf -oL timeout 300 $N ./uwin_pingpong --server --port $PORT --size $s --rounds 4100" > $L.srv.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $SW && sudo stdbuf -oL timeout 290 $N ./uwin_pingpong --client 131.159.102.20 --port $PORT --size $s --rounds 4100 --out /tmp/e2_loom_cpu_$s.txt" > $L.cli.log 2>&1
    wait $sp
    on rose "cat /tmp/e2_loom_cpu_$s.txt" > $L.oneway_ns.txt
    echo "e2 loom cpu $s: $(grep -hE '^one-way' $L.cli.log | cut -c1-200) $(grep -hoE 'PINGPONG (PASS|FAIL)' $L.cli.log $L.srv.log | tr '\n' ' ')"
done
}
[[ "${PARTS:-E4 E2 E2C E5 E1}" == *E5* ]] && {
echo "=== E5 ce_coll ($(date -u +%T))"
for c in ag a2a rs ar_ring ar_direct bc; do for s in 4096 65536 1048576 16777216; do
    PORT=$((PORT + 2)); L=$OUT/e5_loom_${c}_$s
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_coll --server --coll $c --size $s --port $PORT" > $L.r0.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 290 $N ./ce_coll --client 131.159.102.20 --coll $c --size $s --port $PORT" > $L.r1.log 2>&1
    wait $sp
    echo "e5 loom $c $s: $(grep -hE '^(server|client) [a-z_0-9]+ [0-9]+ B' $L.r0.log $L.r1.log | sed 's/(us per collective, //' | tr '\n' ' ') $(grep -hE 'FAIL' $L.r0.log $L.r1.log | cut -c1-120 | tr '\n' ' ')$(grep -hoE 'COLL (PASS|FAIL)' $L.r0.log $L.r1.log | tr '\n' ' ')"
done; done
dm
}
[[ "${PARTS:-E4 E2 E2C E5 E1}" == *E1* ]] && {
echo "=== E1 same data with ack ($(date -u +%T))"
for dst in v80 host; do for size in 4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864; do
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024; PORT=$((PORT + 2)); L=$OUT/e1_loom_${dst}_$size
    lv=""; [ $dst = v80 ] && lv="--land-v80 --no-stamp --trace 2"
    on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --server $lv --size $size --port $PORT --ack" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 280 $N ./ce_remote --client 131.159.102.20 --reps 10 --burst $burst --prog --port $PORT --ack" > $L.client.log 2>&1
    wait $sp
    if [ $dst = host ]; then land=$(grep -E '^(ok|FAIL) +copy' $L.server.log | sed -nE 's/.*after the first data \(([0-9.]+) GB\/s\).*/\1/p' | tr '\n' ' ')
    else land=$(sed -nE 's/^ +trace: .*V80 W beats \+[0-9]+, first [0-9.]+ us, last [0-9.]+ us \(([0-9.]+) GB\/s\).*/\1/p' $L.server.log | tr '\n' ' '); fi
    ack=$(sed -nE 's/^ +ack back [0-9.]+ us after the first start \(([0-9.]+) GB\/s sender-seen\).*/\1/p' $L.client.log | tr '\n' ' ')
    echo "e1 loom -> $dst $size x $burst: landed $land| acked $ack| $(grep -cE '^FAIL' $L.client.log $L.server.log | tr '\n' ' ')FAIL lines $(grep -hoE 'G4 (PASS|FAIL)' $L.client.log $L.server.log | tr '\n' ' ')"
done; done
}
dm | tee $OUT/dmesg_end.txt
echo "LOOM SESSION: done $(date -Is) $OUT"
