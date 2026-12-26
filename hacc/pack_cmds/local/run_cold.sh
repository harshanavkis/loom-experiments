#!/usr/bin/env bash
# run_cold.sh '<booking end>' <commands file> [...]: the Loom image, both cards, NO pings after programming, one load per commands file (12-26, cThread::announce)
set -u; E=${1:?end}; shift; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; R=$H/$(date -u +%Y%m%d_%H%M)_cold; mkdir -p $R; ln -sfn $R $H/pack_cmds/local/last_cold
for f in "$@"; do O=$R/$f; mkdir -p $O; cp $H/pack_cmds/local/$f.cmds $O/; [ $f = c2_cold_soak ] || echo 'touch "$OUT/release"' > $O/z_release.cmds
    END="$E" OUT=$O DRV=$LP/hacc-throt-k6.8.0-163 DRVOPT="dmabuf_area=1" GST=$LP/hacc-gpu-stage-local STAGE=$LP/hacc-stage-land1 BYTES=0 WINS= RDMA=0 HOLD=8 bash $H/pack_cmds/local/gpu_pair_cold.sh > $O/start.log 2>&1
    grep -q '^SERVER RESTORED' $O/start.log || { echo "NOT RESTORED after $f" >> $R/session.log; break; }; echo "restored after $f $(TZ=Europe/Zurich date +%T)" >> $R/session.log; done; echo "COLD RUN END" >> $R/session.log
