#!/usr/bin/env bash
# GPU-initiated RDMA with 8 and with 16 open host reads, and Loom, in ONE booking of hacc-gpu-u55c-01 (~45 min of work, book 60): run_rd16.sh '<booking start>' '<booking end>'     (YYYY-MM-DD HH:MM, Zurich; tmux on clara; the owner logs in once)
# (1) driver and programs of Coyote's HEAD, compiled on the server; (2) the 8-read image loom-u55c-rdma-land; (3) the 16-read image loom-u55c-rdma-rd16: both with the SAME driver, programs and commands; (4) Loom, image land1, if 15 min are left; then the table.
# Folder <now>_rd16/{rdma8,rdma16,loom}, log session.log. The server is restored after each part. ONLY="rdma8 rdma16" leaves parts out. PRE=1: only the checks before the booking
set -u; S=${1:?start}; E=${2:?end}; H=$HOME/loom-experiments/hacc; X=$H/pack_cmds/rd16; F=$H/pack_cmds/fair; LP=${LP:-/scratch/harshanavkis/loom-proj}; C=$LP/Coyote; G=hacc-gpu-u55c-01; START_SH=${START_SH:-$H/gpu/start_when_logged_in.sh}
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }; e=$(TZ=Europe/Zurich date -d "$E" +%s); left() { echo $(( (e - $(date +%s)) / 60 )); }; now() { TZ=Europe/Zurich date '+%Y-%m-%d %H:%M'; }
# before the booking: everything that must be there
bad=0; I=$HOME/coyote-bitstreams/loom-u55c-rdma-rd16/hw/bitstreams/cyt_top.bit; N=$LP/hacc-stage-rdma-rd16
[ -s $N/cyt_top.bit ] || { [ -s $I ] && mkdir -p $N && cp $I $N/ && cp $LP/hacc-stage-rdma-land/uwin_pingpong $N/; } || { echo "MISSING: the 16-read image ($I)"; bad=1; }
[ -s $N/cyt_top.bit ] && { cmp -s $N/cyt_top.bit $LP/hacc-stage-rdma-land/cyt_top.bit && { echo "BAD: both images are the same file"; bad=1; }; md5sum $LP/hacc-stage-rdma-land/cyt_top.bit $N/cyt_top.bit $LP/hacc-stage-land1/cyt_top.bit; }
q=$(git -C $C show HEAD:driver/include/coyote_defs.h | grep -A2 'ifdef PLATFORM_ULTRASCALE_PLUS' | grep -oE 'QDMA_N_C2H_QUEUES [0-9]+' | awk '{print $2}'); [ "${q:-0}" -ge 48 ] || { echo "BAD: the committed driver opens ${q:-?} host write queues, the 16-read image needs 48"; bad=1; }
[ -z "$(git -C $C status --short driver examples/loom_switch/gpu | grep -vE '^\?\?|gpu/Makefile$')" ] || { echo "BAD: driver or programs with uncommitted changes"; bad=1; }
bash $C/examples/loom_switch/gpu/check_settings.sh | grep -v '^ok' && bad=1; for f in $X/{0_image,c_small,l_loom}.cmds $F/{a_fair_rdma,b_xl_rdma}.cmds; do [ -s $f ] || { echo "MISSING: $f"; bad=1; }; done
[ $bad = 0 ] && echo "READY" || { echo "NOT READY"; exit 1; }; [ -n "${PRE:-}" ] && exit 0
R=$H/$(date -u +%Y%m%d_%H%M)_rd16; mkdir -p $R; echo "folder $R"; exec > $R/session.log 2>&1
say "waiting for $S and the login"; while [ $(date +%s) -lt $(TZ=Europe/Zurich date -d "$S" +%s) ]; do sleep 5; done
until timeout 40 ssh -n -o BatchMode=yes -o ConnectTimeout=15 $G 'test -r ~/.ssh/authorized_keys && echo LOGIN_OK' 2> /dev/null | grep -q LOGIN_OK; do [ $(left) -gt 32 ] || { say "NOT STARTED: no login (both RDMA images need 32 min)"; exit 1; }; sleep 15; done; say "login works, $(left) min left"
( cd $C; LBL=hacc-q48 S=$G bash $H/pack_cmds/area/build_drv.sh > $R/driver_build.log 2>&1 ) & bash $X/build_programs.sh > $R/programs_build.log 2>&1; wait
D=$(sed -n 's/^DRIVER OK //p' $R/driver_build.log); say "driver ${D:-FAILED} ($(cat $D/COMMIT 2> /dev/null)); $(tail -1 $R/programs_build.log)"; [ -n "$D" ] || { cat $R/driver_build.log; say "no driver: stopping"; exit 1; }
part() { # part <name> <image folder> <BYTES> <files ...>
    local O=$R/$1 st=$2 b=$3; case " ${ONLY:-rdma8 rdma16 loom} " in *" $1 "*) ;; *) return 0;; esac; shift 3; mkdir -p $O; cp "$@" $O/; echo 'say "all done: release"; touch "$OUT/release"' > $O/z_release.cmds; say "$(basename $O): $(left) min left"
    START="$(now)" END="$E" OUT=$O DRV=$D DRVOPT="dmabuf_area=1" GST=$LP/hacc-gpu-stage-rd16 STAGE=$LP/$st BYTES=$b WINS= RDMA=0 LOGIN_BY=780 HOLD=6 bash $START_SH > $O/start.log 2>&1
    say "$(basename $O): $(grep -E '^SERVER|NOT STARTED|FAILED' $O/start.log | tail -1); $(grep -cE ': PASS' $O/start.log) passed, $(grep -cE ': FAIL' $O/start.log) failed; $(grep -h 'host write queues' $O/start.log)"
    grep -q '^SERVER RESTORED' $O/start.log || { say "the server was not restored after $(basename $O): stopping here"; exit 1; }; }
part rdma8 hacc-stage-rdma-land 0 $X/0_image.cmds $F/{a_fair_rdma,b_xl_rdma}.cmds $X/c_small.cmds
if grep -q 'FAILED: up' $R/rdma8/start.log 2> /dev/null; then      # the card may refuse the 48 queues (never tried before 12-25): then the driver before, which cannot run the 16-read image
    zcat $R/rdma8/dmesg.txt.gz 2> /dev/null | grep -aE 'not granted|failed to enable' | head -3; D=$LP/hacc-area-k6.8.0-163; ONLY="rdma8 loom"; mv $R/rdma8 $R/rdma8_48_queues_failed; say "the driver with 48 write queues did not come up: again with $D, WITHOUT the 16-read image"; part rdma8 hacc-stage-rdma-land 0 $X/0_image.cmds $F/{a_fair_rdma,b_xl_rdma}.cmds $X/c_small.cmds; fi
part rdma16 hacc-stage-rdma-rd16 0 $X/0_image.cmds $F/{a_fair_rdma,b_xl_rdma}.cmds $X/c_small.cmds
[ $(left) -ge 15 ] && part loom hacc-stage-land1 1 $X/0_image.cmds $X/l_loom.cmds || say "Loom left out: $(left) min left"
case " ${ONLY:-} " in *" posters "*) part posters hacc-stage-rdma-rd16 0 $X/0_image.cmds $X/d_posters.cmds; python3 -I $X/table_posters.py $R/posters | tee $R/table.txt; say "ALL DONE"; exit 0;; esac      # ONLY=posters: small messages with 16 / 24 / 32 posting work-groups (12-25)
say "ALL DONE"; python3 -I $X/table_rd16.py $R | tee $R/table.txt
