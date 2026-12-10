#!/usr/bin/env bash
# 2026-12-05 (owner: make loom-switch-c3 the standard image, "but maybe run loom experiments to see if there is no major
# regression first"): the paper evaluation's runs that use the Loom U280 image and only amy + rose (RERUN_20261111.md
# section 3 steps fig8ab, reads, brkdown, lstep2, redloom2), same scripts and binaries as the 2026-11-11 f6m rerun, with
# LOOM_IMG = loom-switch-c3 (RDMA_IMG = perf_rdma-f6m as then, for the same-day RDMA series of fig8ab/reads/brkdown).
# lstep2 uses run_lstep2_w32_20261205.sh (= run_lstep_w32_20261028.sh with ALL="amy rose": clara not set up).
# Not run: RDMA-only steps (rdchunk, coll2f, redrdma2: image unchanged) and the three-host steps (l3w32, coll3, lpairbw).
# Compare with: 8a/8b e5_ptdma/20261111_1933_fig9s_f6m, 8c e2/20261111_1945_reads, 9 e5_ptdma/20261111_2010_lstep +
# 20261111_2019_redloom. Hosthog: amy + rose claimed here (NO_HOG exists, so the nested scripts do not claim).
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_IMG=$B/loom-switch-c3/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
START=${START:-fig8ab}
HOG="amy rose"
C=/scratch/harshanavkis/loom-proj/Coyote/examples; P=$X/perf_rdma_landing
BINS="$C/loom_ce/sw/build_fid/ce_pingpong $C/loom_ce/sw/build_fid/ce_remote $C/loom_ce/sw/build_fid/ce_dispatch $C/loom_switch/sw/build_fid/uwin_pingpong $C/loom_switch/sw/build_fid/get_bench $C/loom_ce/sw/build_ackstep/ce_colln $C/loom_ce/sw/build_red/ce_colln $C/loom_switch/sw/build/csrs $P/build_fid/rdma_pingpong $P/build_fid/rdma_dispatch $P/build_fid/landing_client $P/build_fid/land_server $X/ptdma_q/ptq_bench"
echo "CHAIN start $(date -Is) START=$START LOOM_IMG $(md5sum < $LOOM_IMG | cut -c1-8) RDMA_IMG $(md5sum < $RDMA_IMG | cut -c1-8)"
source /scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/hosthog_loom.sh
hog_claim 180 $HOG || { echo "CHAIN STOPPED: hosthog"; exit 1; }
healthy() {
    local h
    for h in $HOG; do
        timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=10 -n $h.dos.cit.tum.de 'lspci -d 10ee: | grep -q "^e1:00.0 .*913f"' \
            || { echo "CHAIN host check: $h not reachable or U280 not on the bus $(date -Is)"; return 1; }
        timeout 60 ssh -o BatchMode=yes -n $h.dos.cit.tum.de "bash -c 'for b in $BINS; do ldd \$b | grep -q \"not found\" && echo \$b; done'" | grep . \
            && { echo "CHAIN host check: $h has binaries with missing libraries (above) $(date -Is)"; return 1; }
    done
    return 0
}
ON=0
step() {   # <name> <retry 0|1> <done pattern> <log> <command...>
    local name=$1 retry=$2 pat=$3 log=$4 att; shift 4
    [ "$name" = "$START" ] && ON=1
    [ $ON = 1 ] || { echo "CHAIN $name skipped (START=$START)"; return 0; }
    for att in 1 2; do
        healthy || { echo "CHAIN STOPPED before $name $(date -Is)"; hog_release; exit 1; }
        echo "CHAIN $name start (attempt $att) $(date -Is) log $log"
        "$@" > $log 2>&1
        if grep -qE "$pat" $log; then echo "CHAIN $name done $(date -Is): $(grep -E "$pat" $log | tail -1)"; return 0; fi
        echo "CHAIN $name FAILED (attempt $att) $(date -Is): $(grep -E 'FAILED|STOPPED|WARN' $log | tail -3 | tr '\n' '|')"
        [ $retry = 1 ] || break
        cp $log $log.attempt$att
    done
    echo "CHAIN STOPPED at $name $(date -Is)"; hog_release; exit 1
}
step fig8ab   1 'FIG9S DONE'     $X/e5_ptdma/run_fig9s_c3.log      env TAG=c3 bash $X/e5_ptdma/run_fig9stage_20261028.sh
step reads    1 'READS DONE'     $X/e2/run_reads_c3.log            bash $X/e2/run_reads_20261026b.sh
step brkdown  1 'BREAKDOWN DONE' $X/e2/run_breakdown_c3.log        bash $X/e2/run_breakdown_20261028.sh
step lstep2   1 'LSTEP DONE'     $X/e5_ptdma/run_lstep2_c3.log     env PARTS="verify2 loom2" LOPT="--window 32" bash $X/e5_ptdma/run_lstep2_w32_20261205.sh
step redloom2 1 'REDSHIFT DONE'  $X/e5_ptdma/run_redloom2_c3.log   bash $X/e5_ptdma/run_redloom2_20261028.sh
echo "CHAIN DONE $(date -Is)"
hog_release
