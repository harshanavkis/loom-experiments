#!/usr/bin/env bash
# start the old-image run as soon as both U55Cs are on their default shell (after the 00:14 reboot a1 was missing); give up at 00:55
R5=$HOME/loom-experiments/hacc/20261219_0025_oldimg2
until [ "$(TZ=Europe/Zurich date +%H%M)" -ge 0055 ] && [ "$(TZ=Europe/Zurich date +%H)" = 00 ]; do
    c=$(timeout 30 ssh -n -o BatchMode=yes -o ConnectTimeout=15 hacc-gpu-u55c-01 'cat /sys/bus/pci/devices/0000:{a1,81}:00.0/{vendor,device} | sort -u | tr -d "\n"; lsmod | grep -c ^loom_coyote' 2>/dev/null | tr -d '\r\n')
    [ "$c" = "0x10ee0x505c0" ] && { echo "== $(TZ=Europe/Zurich date +%T) both cards on the default shell: starting"; cd $HOME && END='2026-12-19 01:30' HOLD=10 OUT=$R5 BYTES=1 WINS= bash $HOME/loom-experiments/hacc/gpu/gpu_pair_run.sh 2>&1 | tee $R5/run.log; exit 0; }
    echo "== $(TZ=Europe/Zurich date +%T) not yet: $c"; sleep 20
done; echo "GAVE UP at 00:55: a1 not back"
