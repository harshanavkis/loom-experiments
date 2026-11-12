#!/usr/bin/env bash
# 2026-11-11 (owner: "run all the experiments again from the evaluation section before the submission", exclusive hosthog
# after killing everyone else's jobs; plan = RERUN_20261111.md section 3): every prototype run of the paper's evaluation on
# loom-switch-f6m + perf_rdma-f6m, same scripts and binaries as the current paper data, in the owner's order:
#   Fig 8 (latency + throughput, reads, RDMA per 4 KiB, breakdown), Fig 9 two ranks (Loom ag/a2a/bc, Loom rs/ar_ring,
#   RDMA, RDMA in-place reductions for the model), Fig 9 three ranks (Loom, RDMA), Loom pair bandwidths (third server).
# Hosthog: claimed BY HAND before the start (amy, rose, clara, 600 min from 19:16 UTC, rerun_20261111/kill_claim.log);
# NO_HOG keeps the nested scripts from claiming / releasing. Released here only after CHAIN DONE (a stop keeps the claim
# for recovery + resume).
# A failed step: retried once if all three hosts answer and every U280 is on the bus; else (and for l3w32, which stops on
# any anomaly by design) CHAIN STOPPED. Resume with START=<step name>.
#   tmux new-session -d -s rerun "bash /home/harshanavkis/loom-experiments/chain_rerun_20261111.sh 2>&1 | tee -a /home/harshanavkis/loom-experiments/chain_rerun_20261111.log"
set -u
X=/home/harshanavkis/loom-experiments; B=/home/harshanavkis/coyote-bitstreams
export LOOM_IMG=$B/loom-switch-f6m/hw/bitstreams/cyt_top.bit RDMA_IMG=$B/perf_rdma-f6m/hw/bitstreams/cyt_top.bit
START=${START:-fig8ab}
HOG="amy rose clara"
C=/scratch/harshanavkis/loom-proj/Coyote/examples; P=$X/perf_rdma_landing
BINS="$C/loom_ce/sw/build_fid/ce_pingpong $C/loom_ce/sw/build_fid/ce_remote $C/loom_ce/sw/build_fid/ce_dispatch $C/loom_switch/sw/build_fid/uwin_pingpong $C/loom_switch/sw/build_fid/get_bench $C/loom_ce/sw/build_ackstep/ce_colln $C/loom_ce/sw/build_red/ce_colln $C/loom_switch/sw/build/csrs $P/build_fid/rdma_pingpong $P/build_fid/bidir_rdma $P/build_fid/rdma_dispatch $P/build_fid/landing_client $P/build_fid/land_server $P/build_rdchunk/rdma_pingpong $P/build_hp/rdma_colln $P/build_hp/bidir_rdma $P/build_red/rdma_colln $P/build_red/bidir_rdma $X/ptdma_q/ptq_bench"
echo "CHAIN start $(date -Is) START=$START LOOM_IMG $(md5sum < $LOOM_IMG | cut -c1-8) RDMA_IMG $(md5sum < $RDMA_IMG | cut -c1-8)"
[ -f $X/NO_HOG ] || { echo "CHAIN STOPPED: $X/NO_HOG missing (nested scripts would claim/release)"; exit 1; }

healthy() {   # all hosts answer, every U280 on the bus (913f at e1:00.0)
    local h
    for h in $HOG; do
        timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=10 -n $h.dos.cit.tum.de 'lspci -d 10ee: | grep -q "^e1:00.0 .*913f"' \
            || { echo "CHAIN host check: $h not reachable or U280 not on the bus $(date -Is)"; return 1; }
        # 2026-11-11 19:3x: amy had lost boost 1.87 from its nix store (every binary failed to load; points empty but the
        # script still printed its DONE line) -> every binary of the chain must resolve all its libraries on every host
        timeout 60 ssh -o BatchMode=yes -n $h.dos.cit.tum.de "bash -c 'for b in $BINS; do ldd \$b | grep -q \"not found\" && echo \$b; done'" | grep . \
            && { echo "CHAIN host check: $h has binaries with missing libraries (above) $(date -Is)"; return 1; }
    done
    return 0
}
hogstat() { local h; for h in $HOG; do echo "hosthog $h: $(timeout 30 ssh -n $h.dos.cit.tum.de 'hosthog status 2>&1 | grep -i exclusive | tr -s " "')"; done; }
release() { local h; for h in $HOG; do echo "hosthog $h: $(timeout 60 ssh -n $h.dos.cit.tum.de 'sudo hosthog release > /dev/null 2>&1 && echo released')"; done; }
ON=0
step() {   # <name> <retry 0|1> <done pattern> <log> <command...>
    local name=$1 retry=$2 pat=$3 log=$4 att; shift 4
    [ "$name" = "$START" ] && ON=1
    [ $ON = 1 ] || { echo "CHAIN $name skipped (START=$START)"; return 0; }
    for att in 1 2; do
        healthy || { echo "CHAIN STOPPED before $name $(date -Is)"; exit 1; }
        echo "CHAIN $name start (attempt $att) $(date -Is) log $log"
        "$@" > $log 2>&1
        if grep -qE "$pat" $log; then echo "CHAIN $name done $(date -Is): $(grep -E "$pat" $log | tail -1)"; return 0; fi
        echo "CHAIN $name FAILED (attempt $att) $(date -Is): $(grep -E 'FAILED|STOPPED|WARN' $log | tail -3 | tr '\n' '|')"
        [ $retry = 1 ] || break
        cp $log $log.attempt$att
    done
    echo "CHAIN STOPPED at $name $(date -Is)"; exit 1
}

hogstat
step fig8ab   1 'FIG9S DONE'     $X/e5_ptdma/run_fig9s_f6m.log      env TAG=f6m bash $X/e5_ptdma/run_fig9stage_20261028.sh
step reads    1 'READS DONE'     $X/e2/run_reads_f6m.log            bash $X/e2/run_reads_20261026b.sh
step rdchunk  1 'RDCHUNK DONE'   $X/e2/run_rdchunk4k_f6m.log        bash $X/e2/run_rdchunk4k_20261027.sh
step brkdown  1 'BREAKDOWN DONE' $X/e2/run_breakdown_f6m.log        bash $X/e2/run_breakdown_20261028.sh
step lstep2   1 'LSTEP DONE'     $X/e5_ptdma/run_lstep2_f6m.log     env PARTS="verify2 loom2" LOPT="--window 32" bash $X/e5_ptdma/run_lstep_w32_20261028.sh
step redloom2 1 'REDSHIFT DONE'  $X/e5_ptdma/run_redloom2_f6m.log   bash $X/e5_ptdma/run_redloom2_20261028.sh
step coll2f   1 'COLL2F DONE'    $X/e5_ptdma/run_coll2f_f6m.log     env PARTS=rdma RVARS=hoststepf bash $X/e5_ptdma/run_coll2fid_20261025.sh
step redrdma2 1 'REDSHIFT DONE'  $X/e5_ptdma/run_redrdma2_f6m.log   env PARTS=rdma2 bash $X/e5_ptdma/run_redshift_f6m_20261111.sh
step l3w32    0 'L3W32 DONE'     $X/e5_ptdma/run_l3w32_f6m.log      bash $X/e5_ptdma/run_l3w32_20261031.sh
step coll3    1 'COLL3 DONE'     $X/e5_ptdma/run_coll3_f6m.log      env PARTS=rdma PERPOINT=1 RVARS=hoststepf bash $X/e5_ptdma/run_coll3.sh
step lpairbw  1 'LPAIRBW DONE'   $X/bidir/run_lpairbw_f6m.log       bash $X/bidir/run_lpairbw_20261101.sh
echo "CHAIN DONE $(date -Is)"
release
