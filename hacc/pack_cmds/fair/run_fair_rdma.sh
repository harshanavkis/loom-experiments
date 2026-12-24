#!/usr/bin/env bash
# RDMA's side of the fairness check and of the larger MoE, a session of its own: run_fair_rdma.sh '<booking end>' (tmux; the server free and restored; programs built by o_xl_loom.cmds). Loom's new driver with dmabuf_area=1, image loom-u55c-rdma-land
set -u; E=${1:?end}; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; R=$H/$(date -u +%Y%m%d_%H%M)_fair_rdma; mkdir -p $R; cp $H/pack_cmds/fair/{a_fair_rdma,b_xl_rdma}.cmds $R/; echo 'say "all done: release"; touch "$OUT/release"' > $R/z_release.cmds; echo "folder $R"
START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END="$E" OUT=$R DRV=$LP/hacc-area-k6.8.0-163 DRVOPT="dmabuf_area=1" GST=$LP/hacc-gpu-stage-fair STAGE=$LP/hacc-stage-rdma-land BYTES=0 WINS= RDMA=0 LOGIN_BY=1200 HOLD=15 bash $H/gpu/start_when_logged_in.sh > $R/start.log 2>&1
grep -E '^SERVER|NOT STARTED|FAILED' $R/start.log | tail -1
