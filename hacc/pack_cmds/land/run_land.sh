#!/usr/bin/env bash
# The HACC session for the image loom-u55c-land1: [ST=<stage folder>] [START='<booking start>'] run_land.sh '<booking end, YYYY-MM-DD HH:MM, Zurich>' (from clara; needs the owner's login on HACC and hacc-gpu-u55c-01 booked).
# First Loom with every switch (a_matrix, b_full), then GPU-initiated RDMA at its best on the same cards, same day (b_rdma_regs.cmds). tmux hacc_land, hacc_land_rdma. ~100 min in all (ESTIMATE).
# May be started before the booking: it waits for START and the login, compiles gpu_moe_fix (hacc-build-01 if there is a login, else the booked server). After b_full the cards stay held for more .cmds files in the
# Loom folder until 25 min before the end (touch <folder>/release ends it earlier), then RDMA runs
set -eu; E=${1:?booking end, e.g. '2026-12-24 12:00'}; H=$HOME/loom-experiments/hacc; X=$H/pack_cmds; LP=/scratch/harshanavkis/loom-proj; NOW="${START:-$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')}"; ST=${ST:-$LP/hacc-stage-land1}
[ -s $ST/cyt_top.bit ] || { echo "no image in $ST"; exit 1; }
A=$H/$(date -u +%Y%m%d_%H%M)_land; R=${A}_rdma; mkdir -p $A $R; cp $X/land/a_matrix.cmds $X/land/b_full.cmds $A/
{ sed -n '1,/^    local ok=1/p' $X/rdma_uc/a_rdma_uc.cmds; cat $X/rdma_uc/b_rdma_regs.cmds; } > $R/b_rdma_best.cmds
cat > $A/run.sh <<EOS
s=\$(TZ=Europe/Zurich date -d '$NOW' +%s); e=\$(TZ=Europe/Zurich date -d '$E' +%s); F=$LP/hacc-gpu-stage-uc/gpu_moe_fix
until [ -s \$F ] || [ \$(date +%s) -gt \$((e - 900)) ]; do bash $X/land/build_moe_fix.sh; [ -s \$F ] || { [ \$(date +%s) -ge \$s ] && S=hacc-gpu-u55c-01 bash $X/land/build_moe_fix.sh; }; [ -s \$F ] || sleep 10; done > $A/build.log 2>&1
START='$NOW' END='$E' OUT=$A STAGE=$ST BYTES=1 WINS=16 RCCL=1 RCCL_WHAT=loom LOGIN_BY=900 HOLD=25 exec bash $H/gpu/start_when_logged_in.sh > $A/start.log 2>&1
EOS
cat > $R/run.sh <<EOS
while tmux has-session -t '=hacc_land' 2>/dev/null; do sleep 2; done
grep -q '^SERVER RESTORED' $A/start.log || { echo 'NOT STARTED: the server was not restored' > $R/start.log; exit 1; }
START="\$(TZ=Europe/Zurich date '+%Y-%m-%d %H:%M')" END='$E' OUT=$R DRV=$LP/hacc-two-rdma-k6.8.0-163 STAGE=$LP/hacc-stage-rdma BYTES=0 WINS= RDMA=0 LOGIN_BY=900 HOLD=8 exec bash $H/gpu/start_when_logged_in.sh > $R/start.log 2>&1
EOS
tmux new-session -d -s hacc_land "bash $A/run.sh"; tmux new-session -d -s hacc_land_rdma "bash $R/run.sh"; echo "started: $A, then $R"
