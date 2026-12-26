#!/usr/bin/env bash
# Full regression of the U280s (no V80) with the fixed driver of 2026-12-26 (Coyote d6f1900e) on amy; rose keeps its image and its driver of 12-23, untouched: theo uses rose's V80. Stops as soon as theo starts something there.   run.sh <n>
N=${1:-1}; D=~/loom-experiments/test_image/20261226_driver_fixes; C=/scratch/harshanavkis/loom-proj/Coyote; T0=$(date +%s); export LOOM_HOG=dev NOV80=1 COMPARE=~/loom-experiments/test_image/20261216_2253_loom-switch-w38hdr1g/regress/metrics.tsv
busy() { timeout 15 ssh -n -o BatchMode=yes -o ConnectTimeout=8 rose "sudo -n journalctl --since @$1 --no-pager 2>/dev/null | grep -cE 'sudo.*theo.*FPGA_BDF'" 2>/dev/null | tail -1; }
b=$(busy $((T0 - 300))); [ "${b:-x}" = 0 ] || { echo "NOT STARTED: theo's tests in the last 5 minutes: ${b:-no answer from rose}" | tee $D/regress_$N.log; exit 1; }
(cd $C && setsid examples/loom_switch/regress.sh $D/regress_$N) > $D/regress_$N.log 2>&1 & p=$!
while kill -0 $p 2> /dev/null; do sleep 5; b=$(busy $T0); [[ $b =~ ^[0-9]+$ ]] && [ "$b" -gt 0 ] && { echo "STOPPED: theo has started a test on rose" >> $D/regress_$N.log; pkill -TERM -s $(ps -o sid= -p $(pgrep -f "regress.sh $D/regress_$N" | head -1) | tr -d ' '); for h in amy rose; do ssh -n $h "~/loom-experiments/ptdma_q/ptq_claim.sh release 0000:e8:00.2" >> $D/regress_$N.log 2>&1; done; break; }; done; echo "RUN END" >> $D/regress_$N.log
