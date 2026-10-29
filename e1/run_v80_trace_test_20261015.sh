#!/usr/bin/env bash
# 2026-10-15: can a V80 landing be clocked by counters while the data streams in (no HBM polling, no window
# read of the data)? Loom program puts rose's V80 -> amy's V80 HBM, ce_remote --server --land-v80 --no-stamp
# --trace 1 (amy's U280 RX_FWD CSR only) and --trace 2 (+ the V80 window's W-beat counter, read through the
# window): first/last change, rate, largest gap between samples. Standard images expected (no setup here).
#   tmux: bash ~/loom-experiments/e1/run_v80_trace_test_20261015.sh 2>&1 | tee ~/loom-experiments/e1/run_v80_trace_test_20261015.log
C=/scratch/harshanavkis/loom-proj/Coyote; CE=$C/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_v80_trace_test; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim ${HOG_MIN:-30} amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/ || { echo "rsync to $h failed"; exit 1; }; done
md5sum $CE/ce_remote | tee $OUT/ce_remote.md5
PORT=24100
for size in ${SIZES:-4096 65536 1048576 67108864}; do   # SIZES (env)
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024
    for tr in 1 2; do
        PORT=$((PORT + 2)); L=$OUT/trace${tr}_$size
        on amy "cd $CE && sudo stdbuf -oL timeout 120 $N ./ce_remote --server --land-v80 --no-stamp --trace $tr --size $size --port $PORT" > $L.server.log 2>&1 & sp=$!
        sleep 4
        on rose "cd $CE && sudo stdbuf -oL timeout 100 $N ./ce_remote --client 131.159.102.20 --reps 3 --burst $burst --prog --port $PORT" > $L.client.log 2>&1 \
            || { echo "TR: client trace $tr $size failed or timed out (logs $L.*), stopping"; wait $sp; exit 3; }
        wait $sp || { echo "TR: server trace $tr $size failed (logs $L.*), stopping"; exit 3; }
        ann=$(sed -nE 's/^(ok|FAIL) +copy .*after the announce \(([0-9.]+) GB\/s\).*/\2/p' $L.server.log | tr '\n' ' ')
        eng=$(sed -nE 's/^ +program: .*\(([0-9.]+) GB\/s\)/\1/p' $L.client.log | tr '\n' ' ')
        echo "TR trace$tr $size x $burst: announce-clock $ann| engine $eng$(grep -qE '^FAIL' $L.*.log && echo ' FAIL' || echo ' (all byte-exact)')"
        grep -E '^ +trace:' $L.server.log | sed 's/^ */    /'
    done
done
echo "TR: done $(date -Is) $OUT"
