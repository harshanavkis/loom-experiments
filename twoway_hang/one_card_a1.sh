#!/usr/bin/env bash
# 2026-12-18 23:15 booking: U55C 81 held by another user's job (their coyote_driver in use), so only U55C a1: the new image (STAGE), our driver for a1
# only (slot=), RX_CTL readback, GPU 0 and GPU 1 read host memory through a1 (gpu_sdma diag: values checked; the read path the die-crossing check is
# about), then a1 back to its default shell. Card 81 is not touched. Definitions (on, ont, HW, W, ST, DRV, GST) from gpu_pair_run.sh, lines 8-15.
set -uo pipefail
P=$HOME/loom-experiments/hacc/gpu/gpu_pair_run.sh; eval "$(sed -n 8,15p $P)"
trap 'say "down a1"; T=300 ont "export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh > /dev/null; lsmod | grep -q \"^loom_coyote \" && { sudo -n /sbin/rmmod loom_coyote; echo rmmod rc \$?; }; [ \"\$(cat /sys/bus/pci/devices/0000:a1:00.0/device)\" = 0x505c ] || { $HW timeout 200 hdev program revert -d 1 --remote 0 > /tmp/hunnibhavi_revert.log 2>&1; echo revert 1 rc \$?; $HWEND }; echo 0 | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null; rm -rf $W /tmp/hunnibhavi_revert.log; for b in a1 81; do echo \"\$b: \$(cat /sys/bus/pci/devices/0000:\$b:00.0/device) \$(basename \$(readlink /sys/bus/pci/devices/0000:\$b:00.0/driver))\"; done" | tee "$OUT/down.log"; say "ONE CARD END"' EXIT
[ "$(on 'cat /sys/bus/pci/devices/0000:a1:00.0/device; lsmod | grep -c ^loom_coyote' | tr -d '\n')" = "0x505c0" ] || { echo "NOT STARTED: a1 not on its default shell, or a loom driver loaded"; exit 1; }
on "mkdir -p $W && chmod 700 $W" > /dev/null; scp -q -o BatchMode=yes $ST/cyt_top.bit $DRV/loom_coyote.ko $GST/{csrs,gpu_sdma,libcoyote.so} $G:$W/ || { echo "copy failed"; exit 1; }
say "program a1"
T=400 ont "export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh > /dev/null; cd $W; $HW timeout 200 hdev program bitstream -d 1 -p $W/cyt_top.bit --hotplug 1 --remote 0 > program_1.log 2>&1; echo program 1 rc \$?; $HWEND
    D=/sys/bus/pci/devices/0000:a1:00.0; echo \"a1: \$(cat \$D/device) driver now: \$(basename \$(readlink \$D/driver 2>/dev/null) 2>/dev/null)\"; [ -e \$D/driver ] && { echo A1 TAKEN BY ANOTHER DRIVER; exit 0; }
    sudo -n /sbin/insmod $W/loom_coyote.ko slot=0000:a1:00.0 ip_addr=0x0AFD4A70 mac_addr=000A350F5D60; echo insmod a rc \$?
    H=/sys/kernel/mm/hugepages/hugepages-1048576kB; echo \$(( \$(cat \$H/nr_hugepages) - \$(cat \$H/free_hugepages) + 16 )) | sudo -n /usr/bin/tee \$H/nr_hugepages > /dev/null; echo \"a1: driver \$(basename \$(readlink \$D/driver))\"; ls /dev/loom_fpga_0_v0 && echo UP_DONE" | tee "$OUT/up_a1.log"
grep -q UP_DONE "$OUT/up_a1.log" && grep -q 'a1: driver loom_coyote$' "$OUT/up_a1.log" || { echo "UP FAILED"; exit 1; }
echo "   RX_CTL / TX_CTL / DRAIN_CTL on a1: $(on "cd $W && LOOM_DEV=loom_fpga LD_LIBRARY_PATH=$W timeout 10 ./csrs 76 66 208" | awk '$1 ~ /^[0-9]+$/ {printf "word %s = %s; ", $1, $NF}')"
for k in 1 2; do for g in 0 1; do say "GPU $g reads host memory through a1, run $k"
    T=100 on "cd $W && LOOM_DEV=loom_fpga GPU=$g LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout 90 ./gpu_sdma diag; echo rc \$?" > "$OUT/diag_a1_gpu${g}_$k.log"
    grep -E '^(ok   diag|FAIL|GPU SDMA FAIL|rc [1-9])' "$OUT/diag_a1_gpu${g}_$k.log" | cut -c1-230; done; done
