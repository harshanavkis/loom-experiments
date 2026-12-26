#!/usr/bin/env bash
# Local plus remote MoE (README 3.24) on hacc-gpu-u55c-01: run_local.sh '<booking end>' [loom] [rdma]     (YYYY-MM-DD HH:MM, Zurich; tmux on clara; the owner has logged in once). PRE=1: only the checks
# Compiles the programs on the server (KEEP=1: takes those of the last time), then a part an image (~5 min to load it, ~3 min of runs), the server is restored after each part; then the table. A part needs 15 min: not started with less.
set -u; E=${1:?end}; shift; PARTS=${*:-loom rdma}; H=$HOME/loom-experiments/hacc; X=$H/pack_cmds/local; LP=/scratch/harshanavkis/loom-proj; G=hacc-gpu-u55c-01; NS=$LP/hacc-gpu-stage-local; DRV=$LP/hacc-throt-k6.8.0-163
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }; e=$(TZ=Europe/Zurich date -d "$E" +%s) || exit 1; left() { echo $(( (e - $(date +%s)) / 60 )); }
bad=0; for f in $DRV/loom_coyote.ko $DRV/loom_coyoteb.ko $LP/hacc-stage-land1/{cyt_top.bit,uwin_pingpong} $LP/hacc-stage-rdma-rd16/{cyt_top.bit,uwin_pingpong} $X/{l_loom,r_rdma}.cmds $X/table_local.py; do [ -s $f ] || { echo "MISSING: $f"; bad=1; }; done
md5sum $LP/hacc-stage-land1/cyt_top.bit $LP/hacc-stage-rdma-rd16/cyt_top.bit | awk '{print substr($1,1,8), $2}'; echo "driver $(cat $DRV/COMMIT)"; [ "$(cat $DRV/COMMIT)" = "$(git -C $LP/Coyote log -1 --format='%h %s' -- driver)" ] || { echo "BAD: the driver is not the committed one"; bad=1; }
bash $LP/Coyote/examples/loom_switch/gpu/check_settings.sh | grep -v '^ok' && bad=1; [ $bad = 0 ] && echo READY || { echo "NOT READY"; exit 1; }; [ -n "${PRE:-}" ] && exit 0
R=$H/$(date -u +%Y%m%d_%H%M)_local; mkdir -p $R; ln -sfn $R $X/last_local; exec > >(tee $R/session.log) 2>&1; say "folder $R, $(left) min left"
K=$(timeout 40 ssh -n -o BatchMode=yes -o ConnectTimeout=20 $G 'uname -r' 2> /dev/null | tail -1); [ "$K" = 6.8.0-163-generic ] || { say "NOT STARTED: kernel '$K' (no login, or the driver was built for another one)"; exit 1; }
[ -n "${KEEP:-}" ] || bash $X/build_local.sh > $R/programs_build.log 2>&1; [ -n "${KEEP:-}" ] || { tail -4 $R/programs_build.log; tail -1 $R/programs_build.log | grep -q '^PROGRAMS OK' || { cat $R/programs_build.log; say "NOT STARTED: the programs"; exit 1; }; }; cp $NS/COMMIT $R/
for p in $PARTS; do
    [ $(left) -ge 15 ] || { say "$p left out: $(left) min left"; continue; }; O=$R/$p; mkdir -p $O; say "$p: $(left) min left"
    case $p in loom) st=hacc-stage-land1 b=1 f=l_loom;; rdma) st=hacc-stage-rdma-rd16 b=0 f=r_rdma;; esac; c=CMDS_$p; for f in ${!c:-$f}; do cp $X/$f.cmds $O/; done;      # CMDS_loom="e_loom s_soak", CMDS_rdma=...: other command files, run in the order of their names
    [ -n "${STAY:-}" ] || echo 'say "all done: release"; touch "$OUT/release"' > $O/z_release.cmds      # STAY=1: the cards stay loaded for further .cmds files until somebody makes $O/release (or 6 min before the end)
    timeout 40 ssh -n -o BatchMode=yes $G 'who; uptime' 2> /dev/null | grep -vE '^\||^\+-|^$' > $O/before.log      # who is logged in is written down, not a reason to stop (owner, 12-26: the booking is ours)
    END="$E" OUT=$O DRV=$DRV DRVOPT="dmabuf_area=1" GST=$NS STAGE=$LP/$st BYTES=$b WINS= RDMA=0 HOLD=${HOLD:-6} bash $H/gpu/gpu_pair_run.sh > $O/start.log 2>&1
    grep -E '^LOCAL|^SOAK|NOT STARTED|FAILED|^SERVER|^STOP|== .*STOP' $O/start.log; grep -q '^SERVER RESTORED' $O/start.log || { say "the server was NOT restored after $p: stopping here"; break; }
done
python3 -I $X/table_local.py $R > $R/table.txt; cat $R/table.txt | cut -c1-240; say "LOCAL RUN END $R"
