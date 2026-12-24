#!/usr/bin/env bash
# One evening on hacc-gpu-u55c-01: run_evening.sh '<booking start>' '<booking end>' (YYYY-MM-DD HH:MM, Zurich; from clara, tmux; the owner logs in once at the start). (1) driver and GPU programs of Coyote's HEAD, compiled on the server,
# (2) GPU-initiated RDMA on the image with LAND_CTL, (3) Loom with RCCL's buffers under the card's 1 GiB entries; then the cards stay held for more .cmds files until 15 min before the end. Folders: <now>_rdma_land, <now>_area
set -u; S=${1:?start}; E=${2:?end}; H=$HOME/loom-experiments/hacc; X=$H/pack_cmds; LP=/scratch/harshanavkis/loom-proj; G=hacc-gpu-u55c-01; T=$(date -u +%Y%m%d_%H%M); R=$H/${T}_rdma_land; A=$H/${T}_area; mkdir -p $R $A
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }; e=$(TZ=Europe/Zurich date -d "$E" +%s); exec > $A/evening.log 2>&1
say "waiting for $S and the login; folders $R, $A"; while [ $(date +%s) -lt $(TZ=Europe/Zurich date -d "$S" +%s) ]; do sleep 5; done
until timeout 40 ssh -n -o BatchMode=yes -o ConnectTimeout=15 $G 'test -r ~/.ssh/authorized_keys && echo LOGIN_OK' 2> /dev/null | grep -q LOGIN_OK; do [ $(date +%s) -lt $((e - 2700)) ] || { say "NOT STARTED: no login"; exit 1; }; sleep 15; done; say "login works"
D=$(S=$G bash $X/area/build_drv.sh | tee /dev/stderr | sed -n 's/^DRIVER OK //p'); NS=$LP/hacc-gpu-stage-area; rm -rf $NS; cp -r $LP/hacc-gpu-stage $NS; ST=$NS S=$G bash $H/gpu/build.sh | tee $A/build.log; ok=0; [ -n "$D" ] && grep -q '^BUILD OK' $A/build.log && ok=1; say "built: driver '${D:-FAILED}', programs $(grep -cE '^BUILD OK' $A/build.log)"
RD=$LP/hacc-two-rdma-k6.8.0-163; case "$D" in *6.8.0-163|"") ;; *) RD=$D; say "the server has another kernel: RDMA with the new driver too" ;; esac
cp $X/rdma_land/a_rdma_land.cmds $R/; echo 'say "all done: release"; touch "$OUT/release"' > $R/z_release.cmds
now() { TZ=Europe/Zurich date '+%Y-%m-%d %H:%M'; }
START="$(now)" END="$E" OUT=$R DRV=$RD STAGE=$LP/hacc-stage-rdma-land BYTES=0 WINS= RDMA=0 LOGIN_BY=2700 HOLD=60 bash $H/gpu/start_when_logged_in.sh > $R/start.log 2>&1; say "RDMA: $(grep -E '^SERVER|NOT STARTED|FAILED' $R/start.log | tail -1)"; python3 -I $X/table_rdma_land.py $R
grep -q '^SERVER RESTORED' $R/start.log || grep -q 'NOT STARTED' $R/start.log || { say "the server was not restored: stopping here"; exit 1; }
[ $ok = 1 ] || { say "no new driver or programs: Loom part not started"; exit 1; }
cp $X/area/{a_area,b_check,c_soak}.cmds $A/
START="$(now)" END="$E" OUT=$A DRV=$D GST=$NS DRVOPT="dmabuf_area=1" STAGE=$LP/hacc-stage-land1 BYTES=1 WINS= RCCL=1 RCCL_WHAT=loom LOGIN_BY=1500 HOLD=15 bash $H/gpu/start_when_logged_in.sh > $A/start.log 2>&1; say "Loom: $(grep -E '^SERVER|NOT STARTED|FAILED' $A/start.log | tail -1)"
