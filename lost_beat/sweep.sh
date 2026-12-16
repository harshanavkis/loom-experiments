#!/usr/bin/env bash
# every pattern in turn; after a failure rose (the receiver) is reprogrammed, which clears the fault (20261216_1/after_only_rose)
D=/home/harshanavkis/loom-experiments/lost_beat; O=$1; shift; export LOOM_HOG="off (no hosthog for dev runs)"; p=19700; dma=0
PTQ="/home/harshanavkis/loom-experiments/ptdma_q/ptq_claim.sh"; BDF="0000:e8:00.2 0000:e9:00.2 0000:c3:00.2 0000:c4:00.2 0000:a1:00.2 0000:a2:00.2 0000:82:00.2 0000:83:00.2"
for j in "$@"; do
    IFS=: read -r l mode n r extra <<< "$j"; p=$((p + 8))
    [ $mode = dma ] && [ $dma = 0 ] && { ssh -n amy "$PTQ claim $BDF" || { echo "ABORT: claim"; break; }; dma=1; }
    if ! PORT=$p EXTRA="${extra//=/ }" $D/run.sh $O $l:$mode:$n:$r; then
        /scratch/harshanavkis/loom-proj/Coyote/scripts/fpga/setup_loom_hosts.sh ${IMG:-/home/harshanavkis/coyote-bitstreams/loom-switch-w38arb1g/hw/bitstreams/cyt_top.bit} none rose > $O/resetup_$l.log 2>&1
        grep -hE '^SETUP (OK|FAILED)' $O/resetup_$l.log; grep -q '^SETUP OK' $O/resetup_$l.log || { echo "ABORT: rose's setup"; break; }
    fi
done
[ $dma = 1 ] && ssh -n amy "$PTQ release $BDF"
echo "SWEEP RUN END"
