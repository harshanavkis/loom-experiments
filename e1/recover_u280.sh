#!/usr/bin/env bash
# 2026-10-15 (generalised 2026-10-19: host = $1, amy|rose): the U280 is off the bus (Pericom switch at e1) after a host reset: JTAG-program the standard U280
# image WITHOUT touching e1:00.0 (it is not the U280), then warm-reboot amy (documented recovery), under a hosthog claim.
# 2026-10-28 (owner: other users on the hosts, reboot only as the last resort): first the U280's root port e0:03.1 is woken
# (runtime PM off, no D3cold), its bridge control set back to 0012 (out of secondary bus reset) and the bus rescanned; if
# the U280 is not back, the JTAG programming, then the same again; the warm reboot only if it is still missing.
set -u
H=${1:?usage: recover_u280.sh amy|rose}
source /home/harshanavkis/loom-experiments/images.sh
C=/scratch/harshanavkis/loom-proj/Coyote; Q=/home/harshanavkis/loom-experiments/qdma_hw
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
source $C/scripts/fpga/hosthog_loom.sh; hog_claim 30 $H || exit 1
# on the host: wake the root port, bridge control 0012, rescan; prints "U280 BACK <device>" if a Xilinx device is at
# e1:00.0 under e0:03.1 (after a host reset e1:00.0 can be the Pericom switch of another slot)
REVIVE='P=0000:e0:03.1; S=/sys/bus/pci/devices/$P; echo on | sudo tee $S/power/control >/dev/null; echo 0 | sudo tee $S/d3cold_allowed >/dev/null;
  echo "root port $P: $(cat $S/power/runtime_status), bridge control $(sudo setpci -s $P BRIDGE_CONTROL) -> 0012, e1:00.0 $(cat /sys/bus/pci/devices/0000:e1:00.0/vendor 2>/dev/null)";
  sudo setpci -s $P BRIDGE_CONTROL=0012; sleep 2; echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 2;
  D=/sys/bus/pci/devices/0000:e1:00.0; [ -e $D ] && [ "$(cat $D/vendor)" = 0x10ee ] && [ "$(basename $(dirname $(readlink -f $D)))" = $P ] && echo "U280 BACK $(cat $D/device)"'
revive() { timeout 60 ssh -o ConnectTimeout=15 -n $H.dos.cit.tum.de "$REVIVE" 2>&1 | sed 's/^/   /' | tee /dev/stderr | grep -q "U280 BACK"; }
echo "== $(date +%T) $H: root port revive + rescan"
revive && { echo "RECOVER: U280 back on $H without JTAG or reboot $(date +%T)"; exit 0; }
echo "== $(date +%T) JTAG program $U280_LOOM on $H U280"
timeout 300 ssh -o ConnectTimeout=15 -n $H.dos.cit.tum.de "sudo pkill -u harshanavkis -x hw_server; lspci -nn -s e1:00.0; \
  xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $Q/program_loom.tcl -tclargs $U280_LOOM 'xcu280*'\" 2>&1 | grep -E 'SELECTED|PROGRAMMED|ERROR'"
echo "== $(date +%T) program exit $?; root port revive + rescan"
sleep 15
revive && { echo "RECOVER: U280 back on $H after JTAG, no reboot $(date +%T)"; exit 0; }
echo "== $(date +%T) U280 still not back: warm reboot $H"
trap - EXIT   # the claim times out by itself after the reboot
timeout 30 ssh -o ConnectTimeout=15 -n $H.dos.cit.tum.de "sudo systemctl reboot"; echo "RECOVER: reboot sent $(date +%T)"
