#!/usr/bin/env bash
# PACK, phase 2 (2026-12-21): when the U280 build dec21_pack1g is staged, test it on amy and rose with test_image.sh (the full
# test incl. step pack: loom_scatter PACK off / on), against the full test of today's image (loom-switch-w38hdr1g, 12-16).
# Run in tmux on clara. Writes PACK CHAIN lines to stdout (watched).
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; B=$C/examples/loom_switch/hw/dec21_pack1g
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-pack1/hw/bitstreams/cyt_top.bit
BASE=/home/harshanavkis/loom-experiments/test_image/20261216_2253_loom-switch-w38hdr1g/regress/metrics.tsv
export LOOM_HOG="off (no hosthog for dev runs)"
echo "PACK CHAIN $(date +%H:%M) waiting for the build (tmux wait_dec21_pack1g)"
while tmux has-session -t wait_dec21_pack1g 2>/dev/null; do sleep 60; done
echo "PACK CHAIN $(date +%H:%M) watcher ended:"; tail -6 $B/wait_build2.out
[ -f "$IMG" ] || { echo "PACK CHAIN STOP: no image $IMG"; exit 1; }
wns=$(grep -oE 'post-route: WNS=-?[0-9.]+' $B/wait_build2.out | grep -oE '[-0-9.]+$')
echo "PACK CHAIN post-route WNS ${wns:-?} ns"
if [ -n "$wns" ] && awk "BEGIN{exit !($wns <= -1.75)}"; then echo "PACK CHAIN HELD: WNS $wns ns (at or below -1.75: not run, owner's rule)"; exit 1; fi
bc=$(grep -oE '^commit: +[0-9a-f]+' $B/BUILD_INFO.txt | grep -oE '[0-9a-f]+$')
d=$(cd $C && git diff --stat $bc HEAD -- hw examples/loom_switch/hw cmake | tail -1)
[ -z "$d" ] || { echo "PACK CHAIN STOP: RTL changed since the build's commit $bc: $d"; exit 1; }
echo "PACK CHAIN $(date +%H:%M) image md5 $(md5sum $IMG | cut -c1-8), commit $bc; test_image.sh starts"
$C/examples/loom_switch/test_image.sh $IMG $BASE > /home/harshanavkis/loom-experiments/pack/test_image_dec21.log 2>&1
echo "PACK CHAIN $(date +%H:%M) test_image.sh ended (rc $?):"
grep -E '^TEST DONE|^TEST FAILED' /home/harshanavkis/loom-experiments/pack/test_image_dec21.log | tail -2
echo "PACK CHAIN END"
