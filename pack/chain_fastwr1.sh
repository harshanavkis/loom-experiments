#!/usr/bin/env bash
# When the U280 build dec22_fastwr1 (master: 64 host writes open, fast translation, faster unpacking, 3 bug fixes) is staged, test it on amy and rose with test_image.sh (full, incl. step pack: loom_scatter
# PACK off / on), against the same baseline as the PACK image (test_image/20261222_0502_loom-switch-pack1). A copy of chain_openwr1.sh. Run in tmux on clara; prints FASTWR lines.
# It does NOT put the standard image back: more tests follow (see loom-next-session-20261222.md), then setup_loom_hosts.sh <w38hdr1g> none amy rose.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; B=$C/examples/loom_switch/hw/dec22_fastwr1; T=/scratch/harshanavkis/loom-proj/Coyote
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-fastwr1/hw/bitstreams/cyt_top.bit
BASE=/home/harshanavkis/loom-experiments/test_image/20261216_2253_loom-switch-w38hdr1g/regress/metrics.tsv; L=/home/harshanavkis/loom-experiments/pack/test_image_fastwr1.log
export LOOM_HOG="off (no hosthog for dev runs)"
echo "FASTWR $(date +%H:%M) waiting for the build (tmux wait_u280fast)"
while tmux has-session -t =wait_u280fast 2>/dev/null; do sleep 60; done
tail -5 /scratch/harshanavkis/loom-proj/wait_u280fast.log
[ -f "$IMG" ] || { echo "FASTWR STOP: no image $IMG (2 unrouted nets, DRC RTSTAT-1, as on 12-22 night? recipe in loom-receiver-open-writes.md, Traps)"; exit 1; }
# the LAST timing (after the post-route pass), not wait_build.sh's "Post Routing" line, which is from before it
wns=$(grep -aoE 'Current Timing Summary \| WNS=-?[0-9.]+' $B/bitgen.log | tail -1 | grep -oE '[-0-9.]+$')
echo "FASTWR last WNS ${wns:-?} ns, md5 $(md5sum $IMG | cut -c1-8), $(grep ^commit $B/BUILD_INFO.txt)"
if [ -z "$wns" ] || awk "BEGIN{exit !($wns <= -1.75)}"; then echo "FASTWR HELD: WNS '$wns' (at or below -1.75, or not found): not run, owner's rule"; exit 1; fi
echo "FASTWR $(date +%H:%M) test_image.sh starts"; $T/examples/loom_switch/test_image.sh $IMG $BASE > $L 2>&1; echo "FASTWR $(date +%H:%M) test_image.sh ended (rc $?)"
grep -E '^TEST DONE|^TEST FAILED' $L | tail -2; s=$(ls -td /home/harshanavkis/loom-experiments/test_image/*fastwr1 | head -1)/summary.txt; echo "FASTWR summary $s"; grep -A1 -E '^pack_' $s | cut -c1-200; echo "FASTWR END"
