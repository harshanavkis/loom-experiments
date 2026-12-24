#!/usr/bin/env bash
# The final code for an hour (a_final.cmds): run_final.sh '<booking end>' (tmux; the server must be free and restored). Compiles Coyote's HEAD programs on the server first (~20 s), driver option dmabuf_area=1, image loom-u55c-land1; restores itself 15 min before the end
set -u; E=${1:?end}; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; G=hacc-gpu-u55c-01; A=$H/$(date -u +%Y%m%d_%H%M)_final; mkdir -p $A; echo "folder $A"; NS=$LP/hacc-gpu-stage-final; rm -rf $NS; cp -r $LP/hacc-gpu-stage-area $NS
ST=$NS S=$G bash $H/gpu/build.sh > $A/build.log 2>&1; grep -q 'BUILD OK ' $A/build.log || { echo "NOT STARTED: build failed"; exit 1; }
cp $H/pack_cmds/final/a_final.cmds $A/
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END="$E" OUT=$A DRV=$LP/hacc-area-k6.8.0-163 GST=$NS DRVOPT="dmabuf_area=1" STAGE=$LP/hacc-stage-land1 BYTES=1 WINS= RCCL=1 RCCL_WHAT=loom LOGIN_BY=1500 HOLD=15 bash $H/gpu/start_when_logged_in.sh > $A/start.log 2>&1
grep -E '^SERVER|NOT STARTED|FAILED|FINAL SOAK' $A/start.log | tail -3
