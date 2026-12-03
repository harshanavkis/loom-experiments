#!/usr/bin/env bash
# amy's U280 runs another user's image (1234:1001, no driver): JTAG-program f6m, remove e1:00.0, rescan. No reboot.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; Q=/home/harshanavkis/loom-experiments/qdma_hw
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-f6m/hw/bitstreams/cyt_top.bit
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 20 amy || { echo "AMY U280 FAILED: hosthog"; exit 1; }
trap hog_release EXIT
on() { timeout ${T:-120} ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }
on 'P=$(basename $(dirname $(readlink -f /sys/bus/pci/devices/0000:e1:00.0))); [ "$P" = 0000:e0:03.1 ] && [ "$(cat /sys/bus/pci/devices/0000:e1:00.0/subsystem_vendor)" = 0x10ee ]' \
    || { echo "AMY U280 FAILED: e1:00.0 is not the U280 under e0:03.1"; exit 1; }
echo "== $(date -u +%T) JTAG program f6m on amy's U280"
T=300 on "lspci -nn -s e1:00.0; xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $Q/program_loom.tcl -tclargs $IMG 'xcu280*'\" 2>&1 | grep -E 'SELECTED|PROGRAMMED|ERROR'"
echo "== $(date -u +%T) remove e1:00.0 + rescan"
on 'echo 1 | sudo tee /sys/bus/pci/devices/0000:e1:00.0/remove >/dev/null; sleep 2; echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2; lspci -nn -s e1:00.0'
on '[ "$(cat /sys/bus/pci/devices/0000:e1:00.0/vendor)" = 0x10ee ] && [ "$(cat /sys/bus/pci/devices/0000:e1:00.0/device)" = 0x913f ]' \
    && echo "AMY U280 OK: 10ee:913f (f6m) $(date -u +%T)" || echo "AMY U280 FAILED: not 10ee:913f after rescan"
