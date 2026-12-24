#!/usr/bin/env bash
# GPU-initiated RDMA with the switches of LAND_CTL off and on: run_rdma_land.sh '<booking end, YYYY-MM-DD HH:MM, Zurich>' ['<booking start>'] (from clara, tmux hacc_rdma_land; needs hacc-gpu-u55c-01 booked and the owner's login there; may be
# started before the booking). Image loom-u55c-rdma-land (Coyote 4682563b, md5 e2d8b578). ~20 min with programming and restoring (ESTIMATE); restores by itself. Table: table_rdma_land.py <OUT>
set -eu; E=${1:?booking end}; S=${2:-$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')}; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; O=$H/$(date -u +%Y%m%d_%H%M)_rdma_land; mkdir -p $O
cp $H/pack_cmds/rdma_land/a_rdma_land.cmds $O/; echo 'say "all done: release"; touch "$OUT/release"' > $O/z_release.cmds
tmux new-session -d -s hacc_rdma_land "START='$S' END='$E' OUT=$O DRV=$LP/hacc-two-rdma-k6.8.0-163 STAGE=$LP/hacc-stage-rdma-land BYTES=0 WINS= RDMA=0 LOGIN_BY=900 HOLD=12 bash $H/gpu/start_when_logged_in.sh > $O/start.log 2>&1"; echo "started: $O"
