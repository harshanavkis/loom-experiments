#!/usr/bin/env bash
# gpu_loom on hacc-gpu-u55c-01 (one U55C, device 1) inside the owner's booking, from clara in tmux:
#   END=HH:MM bash gpu_run.sh            check, card + driver + pages up (loom_pair.sh's functions), the modes one by one, down
# A mode's failure does not stop the next; down always runs. Nothing starts later than END - 15 min.
set -uo pipefail
S=${S:-hacc-gpu-u55c-01}; END=${END:?END=HH:MM}; H=$(cd "$(dirname "$0")" && pwd); GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage
export OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_gpu_loom}; mkdir -p "$OUT"
eval "$(set -- up $S $S; sed -n '/^STAGE=/,/^guard()/p' "$H/../loom_pair.sh" | sed "s/^CMD=.*/A=$S; B=$S/; /^guard()/d; /^set /d")"
PAGES=16
say "checks"; on $S 'id -nG; who; echo "card $(cat /sys/bus/pci/devices/0000:a1:00.0/device)"; for d in 03:00.0 25:00.0; do echo "GPU $d $(basename $(readlink /sys/bus/pci/devices/0000:$d/driver))"; done; pgrep -a -u $(id -u) gpu_loom' | tee "$OUT/check.log"
grep -q vivado_developers "$OUT/check.log" || { echo "GPU RUN FAILED: no login, or no vivado_developers"; exit 1; }
in_time 900 || { echo "GPU RUN NOT STARTED: less than 15 min to $END"; exit 1; }
trap 'say "down"; down_one $S && echo "SERVER RESTORED" || echo "SERVER NOT RESTORED: see $OUT/down_$S.log"; say "GPU RUN END ($OUT)"' EXIT
if up_one $S; then
    scp -q -o BatchMode=yes $GST/gpu_loom $GST/libcoyote.so $S:$W/ 2> /dev/null
    for m in ${MODES:-"rocm:1048576" "register:1048576" "cpu2gpu:4096" "cpu2gpu:1048576" "gpu2host:4096" "gpu2host:1048576" "gpu2gpu:4096" "gpu2gpu:1048576"}; do
        in_time 600 || { echo "STOPPED: less than 10 min left"; break; }
        n=${m%%:*}_${m##*:}; say "$n"
        T=80 on $S "cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 60 ./gpu_loom ${m%%:*} ${m##*:}; echo rc \$?" | tee "$OUT/$n.log"
        ont $S 'sudo -n dmesg | tail -n 60' | grep -iE 'amdgpu.*(fault|reset|hang|error)|coyote export|kernel BUG|Oops' | tail -n 4 | tee -a "$OUT/kernel_$n.log"
        grep -q 'kernel BUG\|Oops\|GPU reset' "$OUT/kernel_$n.log" && { echo "STOPPED: kernel trouble"; break; }
    done
fi
