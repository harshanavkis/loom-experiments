#!/usr/bin/env bash
# Waits for the new U55C image (dec17_u55c_opt2 -> ~/coyote-bitstreams/loom-u55c-w38hdr1g2), checks its routed placement for direct die crossings on the PCIe read
# data, stages it (hacc-stage2) and runs its read test in the booking. auto_new_image.sh <END> <latest start HH:MM> <P>
E=$1; LATEST=$2; P=$3; B=$HOME/coyote-bitstreams/loom-u55c-w38hdr1g2/hw/bitstreams/cyt_top.bit; N=/scratch/harshanavkis/loom-proj/netlist_sim/dec17_u55c_opt2; S2=/scratch/harshanavkis/loom-proj/hacc-stage2
say() { echo "$(TZ=Europe/Zurich date +%T) $*"; }
late() { [ "$(date +%s)" -gt "$(TZ=Europe/Zurich date -d "$LATEST" +%s)" ]; }
while ! { [ -f $B ] && [ $(( $(date +%s) - $(stat -c %Y $B) )) -gt 30 ]; }; do late && { say "AUTO STOPPED: no image by $LATEST"; exit 1; }; tmux has-session -t =bit_dec17_u55c_opt2 2>/dev/null || [ -f $B ] || { sleep 120; [ -f $B ] || { say "AUTO STOPPED: the build ended without an image"; exit 1; }; }; sleep 10; done
say "image $(md5sum < $B | cut -c1-8)"
while ! grep -q '^LAGUNA DONE' $N/laguna_routed.out 2>/dev/null; do late && { say "AUTO STOPPED: crossing check not finished"; exit 1; }; sleep 5; done
python3 $HOME/loom-experiments/read_bits/pairs.py $N/laguna.txt | tee /tmp/claude-1005/auto_pairs.txt; grep -q 'core_rc_' /tmp/claude-1005/auto_pairs.txt && { say "AUTO STOPPED: the image has a direct crossing on the PCIe read data"; exit 1; }
mkdir -p $S2 && cp /scratch/harshanavkis/loom-proj/hacc-stage/* $S2/ && cp $B $S2/cyt_top.bit && cmp $B $S2/cyt_top.bit || { say "AUTO STOPPED: staging"; exit 1; }
late && { say "AUTO STOPPED: too late for $E"; exit 1; }
O=$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_new_image; mkdir -p $O; echo $E > $O/end; say "starting the test: $O"
ONLY=new OUT=$O END=$E NEW=$S2 bash $HOME/loom-experiments/hacc/slot_reads_sdma.sh $P > /dev/null 2>&1; say "AUTO DONE $O"; grep -E '^== |run [0-9]+:|long reads|line bit|GPU (SDMA|NET)|window 32.*1048576|DOWN_OK|FAIL' $O/slot.log | cut -c1-200
