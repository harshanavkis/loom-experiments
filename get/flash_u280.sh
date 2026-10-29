#!/usr/bin/env bash
# Flash a U280 on amy or rose and load the 0930 driver with the host's identity.
# Their repos are older than clara's, so this does by hand what clara's
# scripts/fpga/program_u280.sh does: driver out, card off the bus, JTAG
# program (by part), link retrain, remove + rescan, insmod, identity check.
#   flash_u280.sh <image.bit>      (run on the target host)
set -uo pipefail
IMG=$1
KO=${KO:-/home/harshanavkis/coyote-drivers/coyote_driver-u280-uwinwc.ko}   # uwin write-combining (9f483002)
TCL=/scratch/harshanavkis/loom-proj/Coyote/examples/loom/hw/program_loom.tcl
case $(hostname) in
  clara) BDF=0000:e1:00.0; IP=0a000002; MAC=000A350E24F2 ;;
  amy)  BDF=0000:e1:00.0; IP=0a000001; MAC=000A350E24D6 ;;
  rose) BDF=0000:e1:00.0; IP=0a000003; MAC=000A350E24E6 ;;   # SLOT1 since 2026-10-05
  *) echo "unknown host $(hostname)" >&2; exit 1 ;;
esac
DEV=/sys/bus/pci/devices/$BDF
echo "== $(hostname) U280 $BDF: $IMG ($(md5sum < $IMG | cut -c1-32))"
lsmod | grep '^coyote_driver ' >/dev/null && sudo rmmod coyote_driver
for f in /sys/bus/pci/devices/${BDF%.*}.*; do [ -e $f ] && echo 1 | sudo tee $f/remove >/dev/null; done   # every function (a factory shell has two)
OUT=$(xilinx-shell -c "export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; export TERM=\${TERM:-xterm}; cd $(dirname $TCL) && vivado -mode batch -nolog -nojournal -notrace -source $TCL -tclargs $IMG 'xcu280*'" 2>&1)
echo "$OUT" | grep -E 'SELECTED|PROGRAMMED|ERROR' | sed 's/^/   /'
echo "$OUT" | grep -q '^PROGRAMMED:' || { echo "programming failed:" >&2; echo "$OUT" | tail -30 >&2; exit 1; }
sleep 15
[ -e $DEV ] && echo 1 | sudo tee $DEV/remove >/dev/null
echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
sleep 2
sudo rmmod coyote_driver 2>/dev/null   # udev auto-load on the rescan
sudo insmod $KO ip_addr=0x$IP mac_addr=$MAC || exit 1
for i in $(seq 1 20); do
  GOT=$(sudo cat /sys/kernel/coyote_sysfs_*/cyt_attr_ip 2>/dev/null | grep -o -E '[0-9a-f]{8}' | head -1)
  [ -n "$GOT" ] && break; sleep 1
done
echo "   driver $(basename $(readlink -f $DEV/driver)), FPGA IP ${GOT:-none}, link $(cat $DEV/current_link_speed) x$(cat $DEV/current_link_width)"
[ "$GOT" = "$IP" ] || { echo "WRONG IDENTITY ${GOT:-none}, want $IP" >&2; exit 1; }
