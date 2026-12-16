#!/usr/bin/env bash
# 4 KiB CPU-store ping-pong: the old image against the fixed one under the same conditions, A B A (each freshly programmed), step L of regress.sh 4 times each
export LOOM_HOG="off (no hosthog for dev runs)"; C=/scratch/harshanavkis/loom-proj/Coyote; O=$1; mkdir -p $O; k=0
for img in loom-switch-w38hdr1g loom-switch-w38arb1g loom-switch-w38hdr1g; do
    k=$((k + 1)); $C/scripts/fpga/setup_loom_hosts.sh /home/harshanavkis/coyote-bitstreams/$img/hw/bitstreams/cyt_top.bit none amy rose > $O/setup_$k.log 2>&1
    [ "$(grep -c '^SETUP OK' $O/setup_$k.log)" = 2 ] || { echo "SETUP FAILED ($k $img)"; break; }
    for i in 1 2 3 4; do (cd $C && STEPS=L examples/loom_switch/regress.sh $O/${k}_$i) > $O/${k}_$i.log 2>&1
        echo "$k $img run $i: $(awk -F'\t' '/pingpong/ {printf "%s %s  ", $1, $2}' $O/${k}_$i/metrics.tsv)"; done
done
echo "AB END"
