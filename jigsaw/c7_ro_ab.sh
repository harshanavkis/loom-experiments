#!/usr/bin/env bash
# A/B: relaxed ordering off vs on at both U280s, 120 MiB guest, dmatest 8 threads x 1000 x 1 MiB, 3 runs each
S=/home/harshanavkis/loom-experiments/jigsaw/c7_logs; mkdir -p $S; J=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/scripts
ro() { for h in amy rose; do ssh -n $h.dos.cit.tum.de "sudo setpci -s e1:00.0 CAP_EXP+8.w=$1:0010; sudo lspci -vvv -s e1:00.0 | grep -o 'RlxdOrd[+-]' | head -1" | sed "s/^/$h /"; done; }
p=${P0:-24300}
for mode in ${MODES:-off on}; do
    [ $mode = off ] && ro 0000 || ro 0010
    for i in $(seq 1 ${RUNS:-3}); do
        cd $J && env DT_THREADS=8 DT_SIZE=1048576 PORT=$p ./run_vm.sh dmatest > $S/ro_${mode}_$i.log 2>&1; p=$((p + 20))
        D=$(grep -oE "/home/harshanavkis/loom-experiments/jigsaw/[0-9_]+_vm_dmatest" $S/ro_${mode}_$i.log | head -1)
        echo "RO $mode run $i: $(grep -E 'summary [0-9]+ tests' $D/guest.log | sort -u | grep -oE '[0-9]+ failures' | awk '{s+=$1; n++} END{print s" failures, "n" threads"}'); was copied $(grep -c 'was copied' $D/guest.log) ($D)"
    done
done
