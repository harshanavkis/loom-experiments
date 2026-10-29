#!/usr/bin/env bash
# 2026-10-23 (owner): 3 ranks Loom on loom-switch-stamp with a larger ack window (TX_CTL 32, then 64; 16 = the 14:54 run
# 20261023_1454_coll3). After each run the card counters: 66 window, 69 cycles waited on the window, 91 rdma packets, 119 full,
# 120 idle-timer, 121 cut.
E=/home/harshanavkis/loom-experiments; CE=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_ce/sw/build
for w in 32 64; do
    echo "WIN $(date -u +%T) window $w"
    WINDOW=$w PARTS=loom SIZES="1024 65536 1048576 16777216" LOOM_IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-stamp/hw/bitstreams/cyt_top.bit \
        bash $E/e5_ptdma/run_coll3.sh > $E/e5_ptdma/run_coll3_win$w.log 2>&1; echo "WIN window $w exit $? ($(grep -E 'COLL3 (DONE|FAILED)' $E/e5_ptdma/run_coll3_win$w.log))"
    for h in amy rose clara; do
        if [ $h = clara ]; then r=$(cd $CE && sudo ./loom_csr 66 69 91 119 120 121 2>&1 | tail -6 | tr '\n' ' ');
        else r=$(ssh -n $h.dos.cit.tum.de "cd $CE && sudo ./loom_csr 66 69 91 119 120 121 2>&1 | tail -6 | tr '\n' ' '"); fi
        echo "WIN window $w counters $h: $r"
    done
done
echo "WIN DONE $(date -u +%T)"
