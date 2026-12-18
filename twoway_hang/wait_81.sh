#!/usr/bin/env bash
# 2026-12-18 23:15 booking (owner: "the booking is ours"): once the other user's coyote_driver on U55C 81 is no longer in use (refcount 0) and the
# one-card run on a1 has ended, unload it, revert 81 to its default shell and start the two-card run (gpu_pair_run.sh, new image, queued commands).
# Never unloads a driver that is in use. Gives up at 00:00 (the run needs ~80 min before 01:30).
set -uo pipefail
R=$HOME/loom-experiments/hacc/20261218_2315_rxlim; P=$HOME/loom-experiments/hacc/gpu/gpu_pair_run.sh; END=01:30; OUT=$R; eval "$(sed -n 8,15p $P)"
until grep -q "ONE CARD END" $R/a1/run.log 2>/dev/null; do sleep 20; done; say "a1 run ended"
while [ "$(TZ=Europe/Zurich date +%H%M)" -lt 2400 ] && [ "$(TZ=Europe/Zurich date +%H)" != 00 ]; do
    rc=$(on 'lsmod | awk "\$1 == \"coyote_driver\" {print \$3}"; echo "dev $(cat /sys/bus/pci/devices/0000:81:00.0/device)"' | tr '\n' ' ')
    if echo "$rc" | grep -qE '^(0 )?dev'; then say "81 free ($rc): unload and revert"
        T=300 ont "export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh > /dev/null; lsmod | grep -q '^coyote_driver ' && { sudo -n /sbin/rmmod coyote_driver; echo rmmod rc \$?; }; [ \"\$(cat /sys/bus/pci/devices/0000:81:00.0/device)\" = 0x505c ] || { $HW timeout 200 hdev program revert -d 2 --remote 0 > /tmp/hunnibhavi_revert.log 2>&1; echo revert 2 rc \$?; $HWEND }; rm -f /tmp/hunnibhavi_revert.log; for b in a1 81; do echo \"\$b: \$(cat /sys/bus/pci/devices/0000:\$b:00.0/device)\"; done" | tee $R/free81.log
        mv $R/queue/*.cmds $R/ && say "starting the two-card run"
        cd $HOME && END=01:30 HOLD=10 OUT=$R STAGE=/scratch/harshanavkis/loom-proj/hacc-stage-rxlim BYTES=5 ROUNDS=1000 WINS= bash $P 2>&1 | tee $R/run.log; exit 0
    fi
    say "81 still in use: $rc"; sleep 60
done
say "81 NOT FREED BEFORE 00:00: no two-card run tonight"
