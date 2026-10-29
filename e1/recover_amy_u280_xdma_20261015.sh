#!/usr/bin/env bash
# 2026-10-15: amy U280 off the bus: JTAG-program the XDMA image (it re-enumerates after a warm reboot; the QDMA image does not), then warm reboot.
# image WITHOUT touching e1:00.0 (it is not the U280), then warm-reboot amy (documented recovery), under a hosthog claim.
set -u
source /home/harshanavkis/loom-experiments/images.sh
C=/scratch/harshanavkis/loom-proj/Coyote; Q=/home/harshanavkis/loom-experiments/qdma_hw
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 amy || exit 1
echo "== $(date +%T) JTAG program $U280_XDMA on amy's U280"
timeout 300 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "sudo pkill -u harshanavkis -x hw_server; lspci -nn -s e1:00.0; \
  xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $Q/program_loom.tcl -tclargs $U280_XDMA 'xcu280*'\" 2>&1 | grep -E 'SELECTED|PROGRAMMED|ERROR'"
echo "== $(date +%T) program exit $?; warm reboot amy"
trap - EXIT   # the claim times out by itself after the reboot
timeout 30 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "sudo systemctl reboot"; echo "RECOVER: reboot sent $(date +%T)"
