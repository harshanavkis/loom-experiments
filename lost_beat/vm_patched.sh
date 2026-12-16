#!/usr/bin/env bash
# is the failed copy of vm_dmatest4g_t8 the stock guest driver's race (jigsaw DESIGN.md C7)? The same step with the patched guest driver, RUNS times; then
# the 4 KiB ping-pong of regress.sh (step L) three times
export LOOM_HOG="off (no hosthog for dev runs)"; C=/scratch/harshanavkis/loom-proj/Coyote; J=$C/examples/loom_switch/jigsaw; O=$1; mkdir -p $O
for i in $(seq ${RUNS:-10}); do
    IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit VMD=$J/vm/out/fix RAM_MB=4096 DT_THREADS=8 DT_SIZE=1048576 DT_ITERS=1000 PORT=$((25000 + 20 * i)) \
        $J/scripts/run_vm.sh dmatest > $O/vm_$i.log 2>&1
    d=$(grep -oE '/home/harshanavkis/loom-experiments/jigsaw/[0-9_]+_vm_dmatest' $O/vm_$i.log | tail -1)
    echo "run $i: $(grep -hoE 'copy[0-9]+: summary [0-9]+ tests, [0-9]+ failures' $d/guest.log 2>/dev/null | sort -u | awk '{n++;t+=$3;x+=$5} END {print n+0, "threads", t+0, "copies", x+0, "failed"}') $(grep -hoE 'ptdma.ko md5 [0-9a-f]+' $d/guest.log | head -1) $d"
done
for i in 1 2 3; do (cd $C && STEPS=L examples/loom_switch/regress.sh $O/L$i) > $O/L$i.log 2>&1; echo "ping-pong $i: $(awk -F'\t' '/pingpong/ {printf "%s %s  ", $1, $2}' $O/L$i/metrics.tsv)"; done
echo "VM PATCHED END"
