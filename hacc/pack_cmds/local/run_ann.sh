#!/usr/bin/env bash
# run_ann.sh '<booking end>': the Loom image with the driver that has announce_ms (loom-proj/hacc-announce-k6.8.0-163): card a1 without it, card 81 with 250 ms; a_announce.cmds (12-26)
set -u; E=${1:?end}; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; O=$H/$(date -u +%Y%m%d_%H%M)_announce; mkdir -p $O; ln -sfn $O $H/pack_cmds/local/last_ann; cp $H/pack_cmds/local/a_announce.cmds $O/
END="$E" OUT=$O DRV=$LP/hacc-announce-k6.8.0-163 DRVOPT="dmabuf_area=1" DRVOPT_A="announce_ms=0" DRVOPT_B="announce_ms=250" GST=$LP/hacc-gpu-stage-local STAGE=$LP/hacc-stage-land1 BYTES=0 WINS= RDMA=0 HOLD=8 bash $H/pack_cmds/local/gpu_pair_ann.sh > $O/start.log 2>&1
