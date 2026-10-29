#!/usr/bin/env bash
# 2026-10-15: are the ~180 us stalls in 16/64 MiB runs driver page faults (TLB misses)? Kprobes (trace_clock mono)
# on both hosts' drivers: vfpga_pfault_handler (+ return) and vfpga_isr, U280 (coyote_driver) and V80
# (coyote_driver_versal), during Loom program puts rose's V80 -> amy (ce_remote --trace 2 / host), 10 runs each;
# ce_remote prints each run's CLOCK_MONOTONIC times to line runs up with the events. Standard images expected.
#   tmux: bash ~/loom-experiments/e1/run_pfault_trace_20261015.sh 2>&1 | tee ~/loom-experiments/e1/run_pfault_trace_20261015.log
C=/scratch/harshanavkis/loom-proj/Coyote; CE=$C/examples/loom_ce/sw/build
N="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_pfault_trace; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim ${HOG_MIN:-30} amy rose || exit 1
on() { ssh -o ConnectTimeout=15 -n "$1.dos.cit.tum.de" "$2"; }
for h in amy rose; do rsync -a $CE/ $h.dos.cit.tum.de:$CE/ || { echo "rsync to $h failed"; exit 1; }; done
md5sum $CE/ce_remote | tee $OUT/ce_remote.md5
KP=/home/harshanavkis/loom-experiments/e1/kp_pfault.sh   # on|off|dump|clear, as root on the host
trap 'for h in amy rose; do on $h "sudo $KP off"; done; hog_release' EXIT   # kprobes off, then hosthog's own release
for h in amy rose; do on $h "sudo $KP on" | sed "s/^/$h: /"; done
[ "$(on amy "sudo grep -c loomkp /sys/kernel/tracing/kprobe_events")" = 6 ] && [ "$(on rose "sudo grep -c loomkp /sys/kernel/tracing/kprobe_events")" = 6 ] \
    || { echo "PF: kprobes not set on both hosts"; exit 1; }
PORT=25100
for c in "v80 67108864" "v80 16777216" "v80 65536" "host 67108864"; do
    set -- $c; dst=$1 size=$2
    burst=$((67108864 / size)); [ $burst -gt 1024 ] && burst=1024
    PORT=$((PORT + 2)); L=$OUT/${dst}_$size
    sflags=""; [ $dst = v80 ] && sflags="--land-v80 --no-stamp --trace 2"
    for h in amy rose; do on $h "sudo $KP clear"; done
    on amy "cd $CE && sudo stdbuf -oL timeout 200 $N ./ce_remote --server $sflags --size $size --port $PORT" > $L.server.log 2>&1 & sp=$!
    sleep 4
    on rose "cd $CE && sudo stdbuf -oL timeout 180 $N ./ce_remote --client 131.159.102.20 --reps 10 --burst $burst --prog --port $PORT" > $L.client.log 2>&1 \
        || { echo "PF: client $dst $size failed (logs $L.*), stopping"; wait $sp; exit 3; }
    wait $sp || { echo "PF: server $dst $size failed (logs $L.*), stopping"; exit 3; }
    for h in amy rose; do on $h "sudo $KP dump" > $L.$h.trace; done
    echo "PF $dst $size x $burst: events amy $(grep -c loomkp $L.amy.trace) (pf_u280 $(grep -c ' pf_u280:' $L.amy.trace), pf_v80 $(grep -c ' pf_v80:' $L.amy.trace)), rose $(grep -c loomkp $L.rose.trace) (pf_u280 $(grep -c ' pf_u280:' $L.rose.trace), pf_v80 $(grep -c ' pf_v80:' $L.rose.trace)); engine GB/s $(sed -nE 's/^ +program: .*\(([0-9.]+) GB\/s\)/\1/p' $L.client.log | tr '\n' ' ')$(grep -qE '^FAIL' $L.*.log && echo ' FAIL')"
done
echo "PF: done $(date -Is) $OUT"
