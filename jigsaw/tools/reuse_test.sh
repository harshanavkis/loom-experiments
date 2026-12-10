#!/usr/bin/env bash
# Port reuse (SO_REUSEADDR in cThread::initRDMA's server): two run_vm.sh regs runs back to back on the same PORT; before
# the change the second one's rose agent failed to bind ("Could not bind a socket", 2026-12-10 11:34).
set -u
export LOOM_HOG="off (no hosthog for dev runs)" PORT=22400
O=/home/harshanavkis/loom-experiments/jigsaw/$(date -u +%Y%m%d_%H%M%S)_port_reuse; mkdir -p $O
exec > >(tee $O/run.log) 2>&1
J=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/scripts
for k in 1 2; do
    echo "== $(date -u +%T) run $k (PORT $PORT)"
    $J/run_vm.sh regs > $O/run$k.log 2>&1
    d=$(grep -oE '/home/harshanavkis/loom-experiments/jigsaw/[0-9_]+_vm_regs' $O/run$k.log | head -1)
    echo "run $k: $(grep -hE 'VM RUN DONE|VM FAILED' $O/run$k.log | head -2 | tr '\n' ' ') | rose: $(grep -hE 'bind|REMOTE PTDMA DEV VM DONE' $d/rose.log 2>/dev/null | head -2 | tr '\n' ' ')"
    echo "$d" >> $O/runs.txt
done
if grep -q "VM FAILED" $O/run1.log $O/run2.log || [ "$(grep -c 'VM RUN DONE' $O/run1.log $O/run2.log | awk -F: '{s+=$2} END {print s}')" != 2 ]; then
    echo "PORT REUSE FAIL ($O)"
else
    echo "PORT REUSE PASS: both runs on port $PORT done ($O)"
fi
