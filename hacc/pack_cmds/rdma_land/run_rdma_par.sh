#!/usr/bin/env bash
# GPU-initiated RDMA with several posting work-groups (b_rdma_par.cmds), a session of its own (~8 min: program both cards, measure, restore):   run_rdma_par.sh '<booking end>'      (tmux; the server must be free and restored)
set -u; E=${1:?end}; H=$HOME/loom-experiments/hacc; LP=/scratch/harshanavkis/loom-proj; R=$H/$(date -u +%Y%m%d_%H%M)_rdma_par; mkdir -p $R; cp $H/pack_cmds/rdma_land/b_rdma_par.cmds $R/; echo 'say "all done: release"; touch "$OUT/release"' > $R/z_release.cmds
echo "folder $R"; START="$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END="$E" OUT=$R DRV=$LP/hacc-two-rdma-k6.8.0-163 GST=$LP/hacc-gpu-stage-split STAGE=$LP/hacc-stage-rdma-land BYTES=0 WINS= RDMA=0 LOGIN_BY=1200 HOLD=15 bash $H/gpu/start_when_logged_in.sh > $R/start.log 2>&1
grep -E '^SERVER|NOT STARTED|FAILED' $R/start.log | tail -1; python3 -I $H/pack_cmds/table_loom_rdma.py $R
