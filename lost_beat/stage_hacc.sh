#!/usr/bin/env bash
# when wait_build.sh has staged the fixed U55C image: into the HACC stage (the old one stays in ~/coyote-bitstreams/loom-u55c-w38arb1g)
S=/home/harshanavkis/loom-experiments/lost_beat/stage_u55c.log; I=/home/harshanavkis/coyote-bitstreams/loom-u55c-w38hdr1g/hw/bitstreams/cyt_top.bit
H=/scratch/harshanavkis/loom-proj/hacc-stage; M=/home/harshanavkis/loom-experiments/hacc/stage.md5
while tmux has-session -t "=stage_u55c" 2>/dev/null; do sleep 30; done
grep -q '^staged: ' "$S" && [ -f "$I" ] || { echo "HACC STAGE NOT UPDATED: no new image ($S)"; exit 1; }
cmp -s $H/cyt_top.bit /home/harshanavkis/coyote-bitstreams/loom-u55c-w38arb1g/hw/bitstreams/cyt_top.bit || { echo "HACC STAGE NOT UPDATED: its image is not the known old one"; exit 1; }
cp $I $H/cyt_top.bit && cmp $I $H/cyt_top.bit && (cd $H && md5sum csrs cyt_top.bit get_bench libcoyote.so loom_bigwin loom_bytes loom_coyote.ko uwin_pingpong uwin_probe) > $M && echo "HACC STAGE READY: cyt_top.bit $(grep cyt_top.bit $M | cut -c1-8) ($(date -Is))"
