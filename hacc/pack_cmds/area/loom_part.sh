#!/usr/bin/env bash
# The last line of run_evening.sh, for when its build check says "programs 0" although all were built (BUILD OK is not at the start of the line in build.log): waits until that script (PID) has ended by itself and the server is
# restored, then starts the Loom part in the same folder.   loom_part.sh <PID of run_evening.sh> <its area folder> <its rdma_land folder> '<booking end>'
set -u; P=${1:?pid}; A=${2:?area folder}; R=${3:?rdma folder}; E=${4:?end}; H=$HOME/loom-experiments/hacc; X=$H/pack_cmds; LP=/scratch/harshanavkis/loom-proj; exec > $A/loom_part.log 2>&1
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
say "waiting for run_evening.sh ($P)"; while kill -0 $P 2> /dev/null; do sleep 1; done
grep -aq 'Loom part not started' $A/evening.log || { say "run_evening.sh did not end there: nothing to do"; exit 1; }
grep -q '^SERVER RESTORED' $R/start.log || { say "the server is not restored: NOT STARTED"; exit 1; }
grep -q ' BUILD OK ' $A/build.log || { say "no programs"; exit 1; }
cp $X/area/{a_area,b_check,c_soak}.cmds $A/; say "starting the Loom part"
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END="$E" OUT=$A DRV=$LP/hacc-area-k6.8.0-163 GST=$LP/hacc-gpu-stage-area DRVOPT="dmabuf_area=1" STAGE=$LP/hacc-stage-land1 BYTES=1 WINS= RCCL=1 RCCL_WHAT=loom LOGIN_BY=1500 HOLD=15 bash $H/gpu/start_when_logged_in.sh > $A/start.log 2>&1
say "Loom: $(grep -E '^SERVER|NOT STARTED|FAILED' $A/start.log | tail -1)"
