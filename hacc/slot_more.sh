#!/usr/bin/env bash
# More tests inside a running slot (slot_reads_sdma.sh is holding the cards and puts the servers back): its functions, without its end.
#   OUT=<its dir> bash slot_more.sh <label> <commands file>      the file uses image / reads / gpu as slot_reads_sdma.sh does
set -uo pipefail
H=$(cd "$(dirname "$0")" && pwd); O=$OUT; LABEL=$1; P=${P:-hacc-u55c-04}; G=hacc-gpu-u55c-01; export END=$(cat $O/end) CARDS=${CARDS:-hacc-gpu-u55c-01=2}
exec > >(tee -a $O/$LABEL.log) 2>&1
eval "$(sed -n '/^HDR=/,/^say "SLOT START/p' $H/slot_reads_sdma.sh | grep -vE '^(O=|trap|say "SLOT START)')"
HDR=/scratch/harshanavkis/loom-proj/hacc-stage; OLD=/scratch/harshanavkis/loom-proj/hacc-stage-old; NEW=/scratch/harshanavkis/loom-proj/hacc-stage2; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; W=/tmp/hunnibhavi_loom; PORT=${PORT0:-24000}
L=$O/$LABEL; mkdir -p $L; IP=$(sed -nE 's/^host ip: ([0-9.]+).*/\1/p' $O/gpu/check_$P.log)
say "MORE START $LABEL: $(left) min left"; source "$2"; say "MORE END $LABEL"
