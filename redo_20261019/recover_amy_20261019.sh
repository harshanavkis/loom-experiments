#!/usr/bin/env bash
# 2026-10-19 ~09:00: amy's V80 inaccessible (probe -1, D3cold) and its U280 off the bus after two failed setups (JTAG
# "node is not accessible"). Documented recovery: JTAG-program the U280 (U280_LOOM) without touching PCI, then warm reboot.
set -u
source /home/harshanavkis/loom-experiments/images.sh
C=/scratch/harshanavkis/loom-proj/Coyote; Q=/home/harshanavkis/loom-experiments/qdma_hw
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 40 amy || exit 1
echo "== $(date +%T) JTAG program $U280_LOOM on amy's U280"
timeout 300 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "sudo pkill -u harshanavkis -x hw_server; pkill -u harshanavkis -x hw_server; lspci -nn | grep -E '10ee|e1:00'; \
  xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $Q/program_loom.tcl -tclargs $U280_LOOM 'xcu280*'\" 2>&1 | grep -E 'SELECTED|PROGRAMMED|ERROR|target'"
rc=$?; echo "== $(date +%T) program exit $rc"
[ "${NO_REBOOT:-}" ] && exit 0
trap - EXIT
timeout 30 ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "sudo systemctl reboot"; echo "RECOVER: reboot sent $(date +%T)"
