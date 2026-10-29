#!/usr/bin/env bash
# 2026-10-15: is the V80 landing time measured right? A/B of regress step 7's Loom program puts rose's V80 -> amy's
# V80 HBM, per size back to back: (stamp) amy's V80 engine polls its HBM for the start flag and the fence and stamps
# them (as regress / the table), (nostamp) ce_remote --no-stamp: amy's CPU reads the fence through the V80 window, timed
# from the announce (includes the TCP announce + client start, ~tens of us: overstates small sizes). Also -> amy's host
# (first data -> fence, CPU) as the reference. Standard images expected on both hosts (no setup here).
#   tmux: bash ~/loom-experiments/e1/run_v80_nostamp_ab_20261015.sh 2>&1 | tee ~/loom-experiments/e1/run_v80_nostamp_ab_20261015.log
C=/scratch/harshanavkis/loom-proj/Coyote; CE=$C/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80_nostamp_ab; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim ${HOG_MIN:-40} amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
rates() { sed -nE 's/^(ok|FAIL) +copy .*fence ([0-9.]+) us after (the start flag \(V80 stamps\)|the announce|the first data) \(([0-9.]+) GB\/s\).*/\4/p' "$1" | tr '\n' ' '; }
PORT=23100
for size in 4096 8192 16384 65536 262144 1048576 4194304 16777216 67108864; do
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024
    for mode in stamp nostamp host; do
        PORT=$((PORT + 2)); L=$OUT/${mode}_$size
        sflags="--land-v80"; [ $mode = nostamp ] && sflags="--land-v80 --no-stamp"; [ $mode = host ] && sflags=""
        on amy "cd $CE && sudo stdbuf -oL timeout 300 $N ./ce_remote --server $sflags --size $size --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 4
        on rose "cd $CE && sudo stdbuf -oL timeout 280 $N ./ce_remote --client 131.159.102.20 --reps 3 --burst $burst --prog --port $PORT" > $L.client.log 2>&1 \
            || { echo "AB: client $mode $size failed or timed out (logs $L.*), stopping"; wait $sp; exit 3; }
        wait $sp || { echo "AB: server $mode $size failed (logs $L.*), stopping"; exit 3; }
        eng=$(sed -nE 's/^ +program: .*\(([0-9.]+) GB\/s\)/\1/p' $L.client.log | tr '\n' ' ')
        echo "AB $mode $size x $burst: landed $(rates $L.server.log)| engine $eng$(grep -qE '^FAIL' $L.*.log && echo ' FAIL' || echo ' (all byte-exact)')"
    done
done
echo "AB: done $(date -Is) $OUT"
