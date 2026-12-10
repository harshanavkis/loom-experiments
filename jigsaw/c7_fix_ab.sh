#!/usr/bin/env bash
# C7 A/B in the VM: the guest's stock ptdma.ko vs ptdma-status-lock.patch (jigsaw/vm/mk_ptdma_fix.sh), interleaved;
# 120 MiB guest, dmatest 8 threads x 1000 x 1 MiB per run, RUNS runs each. No hosthog (owner 12-09: dev runs).
#   env: RUNS (default 11 = 88,000 copies per arm), MODES (default "stock fix"), P0 (port base)
export LOOM_HOG="off (no hosthog for dev runs)"
S=/home/harshanavkis/loom-experiments/jigsaw/c7_logs; mkdir -p $S
J=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw
p=${P0:-24600}
declare -A TOT FAIL
for i in $(seq 1 ${RUNS:-11}); do
    for mode in ${MODES:-stock fix}; do
        [ $mode = fix ] && vmd=$J/vm/out/fix || vmd=$J/vm/out
        cd $J/scripts && env VMD=$vmd DT_THREADS=8 DT_SIZE=1048576 PORT=$p ./run_vm.sh dmatest > $S/fix_${mode}_$i.log 2>&1; p=$((p + 20))
        D=$(grep -oE "/home/harshanavkis/loom-experiments/jigsaw/[0-9_]+_vm_dmatest" $S/fix_${mode}_$i.log | head -1)
        sum=$(grep -hoE 'copy[0-9]+: summary [0-9]+ tests, [0-9]+ failures' $D/guest.log 2>/dev/null | sort -u)
        t=$(echo "$sum" | awk '{s+=$3} END{print s+0}'); f=$(echo "$sum" | awk '{s+=$5} END{print s+0}')
        TOT[$mode]=$(( ${TOT[$mode]:-0} + t )); FAIL[$mode]=$(( ${FAIL[$mode]:-0} + f ))
        echo "$(date -u +%T) $mode run $i: $t copies, $f failures, $(echo "$sum" | grep -c summary) threads; was copied $(grep -c 'was copied' $D/guest.log 2>/dev/null), timed out $(grep -c 'timed out' $D/guest.log 2>/dev/null); $(grep -oE 'ptdma.ko md5 [0-9a-f]+' $D/guest.log 2>/dev/null); $(grep -E '^VM (FAILED|RUN DONE)' $S/fix_${mode}_$i.log | cut -c1-60) ($D)"
    done
done
for mode in ${MODES:-stock fix}; do echo "C7 FIX A/B $mode: ${TOT[$mode]} copies, ${FAIL[$mode]} failures"; done
