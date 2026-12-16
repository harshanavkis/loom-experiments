#!/usr/bin/env bash
# GPU <-> GPU over the network inside hacc-gpu-u55c-01: GPU 1 - U55C 81:00.0 (device 2) - HACC's switch - U55C a1:00.0 (device 1) - GPU 0.
# No driver change: both cards are programmed first, the driver loads them with one address, the setip ioctl gives each its own.
#   END=HH:MM bash gpu_pair_run.sh        (tmux; only this server booked; always restores both cards)
set -uo pipefail
G=hacc-gpu-u55c-01; END=${END:?END=HH:MM}; H=$(cd "$(dirname "$0")" && pwd); GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; ST=/scratch/harshanavkis/loom-proj/hacc-stage; W=/tmp/hunnibhavi_loom
OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_gpu_pair}; mkdir -p "$OUT"; say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
clean() { tr -d '\r' | sed 's/\x1b\[[0-9;]*[a-zA-Z]//g' | grep -vE '^\||^\+-|Ubuntu 22.04 \(x86_64\)|^Connection to .* closed|^$'; }
on()  { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 $G "$1" 2>&1 | clean; }
ont() { timeout --foreground "${T:-60}" ssh -tt -o BatchMode=yes -o ConnectTimeout=20 $G "$1" 2>&1 < /dev/null | clean; }
left=$(( $(TZ=Europe/Zurich date -d "$END" +%s) - $(date +%s) )); [ $left -gt 900 ] || { echo "PAIR RUN NOT STARTED: $left s to $END"; exit 1; }
[ "$(on 'cat /sys/bus/pci/devices/0000:{a1,81}:00.0/device | sort -u | tr -d "\n"; lsmod | grep -c ^loom_coyote')" = "0x505c0" ] || { echo "PAIR RUN NOT STARTED: the cards are not on their default shell"; exit 1; }
down() {
    say "down"; on "cd $W 2>/dev/null && md5sum program_*.log" > /dev/null; for f in program_1.log program_2.log; do scp -q -o BatchMode=yes $G:$W/$f "$OUT/" 2> /dev/null; done; ont 'sudo -n dmesg | sed -n "/Loading Coyote/,\$p"' | gzip > "$OUT/dmesg.txt.gz"
    T=500 ont 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; lsmod | grep -q "^loom_coyote " && { sudo -n /sbin/rmmod loom_coyote; echo "rmmod rc $?"; }
        for d in 1 2; do b=$([ $d = 1 ] && echo a1 || echo 81); [ "$(cat /sys/bus/pci/devices/0000:$b:00.0/device)" = 0x505c ] || { timeout 200 hdev program revert -d $d --remote 0 > /tmp/hunnibhavi_revert.log 2>&1; echo "revert $d rc $?"; sleep 4; }; done
        echo 0 | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null; rm -rf '$W' /tmp/hunnibhavi_revert.log ~/.Xilinx ~/.Xil
        for b in a1 81; do echo "$b: $(cat /sys/bus/pci/devices/0000:$b:00.0/device) $(basename $(readlink /sys/bus/pci/devices/0000:$b:00.0/driver))"; done; echo "modules $(lsmod | grep -c ^loom_coyote)"' | tee "$OUT/down.log"
    [ "$(grep -c '0x505c xclmgmt' "$OUT/down.log")" = 2 ] && grep -q 'modules 0' "$OUT/down.log" && echo "SERVER RESTORED" || echo "SERVER NOT RESTORED"; say "PAIR RUN END ($OUT)"; }
trap down EXIT
on "mkdir -p $W && chmod 700 $W" > /dev/null; scp -q -o BatchMode=yes $ST/{cyt_top.bit,loom_coyote.ko} $GST/{gpu_pp,libcoyote.so} $G:$W/ 2> /dev/null || { echo "PAIR RUN FAILED: copy"; exit 1; }
say "program both cards"
T=500 ont 'export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; cd '$W'; for d in 1 2; do timeout 200 hdev program bitstream -d $d -p '$W'/cyt_top.bit --hotplug 1 --remote 0 > program_$d.log 2>&1; echo "program $d rc $?"; done
    for b in a1 81; do D=/sys/bus/pci/devices/0000:$b:00.0; echo "$b: $(cat $D/device) x$(cat $D/current_link_width) BAR4 $(sed -n 5p $D/resource)"; [ "$(cat $D/device)" = 0x913f ] && read -r _ e _ < <(sed -n 5p $D/resource) && [ $((e)) -gt 0 ] || { echo CARD_BAD; exit 1; }; done
    sudo -n /sbin/insmod '$W'/loom_coyote.ko ip_addr=0x0AFD4A72 mac_addr=000A350F5218; echo "insmod rc $?"; sleep 3; echo 16 | sudo -n /usr/bin/tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages > /dev/null; ls /dev/loom_fpga_*_v0
    sudo -n dmesg | grep -oE "fpga device id [0-9]+, pci bus [0-9a-f]+" | tail -n 2; echo UP_DONE' | tee "$OUT/up.log"
grep -q UP_DONE "$OUT/up.log" && [ "$(grep -o '/dev/loom_fpga_[0-9]*_v0' "$OUT/up.log" | sort -u | wc -l)" = 2 ] || { echo "PAIR RUN FAILED: up"; exit 1; }
A1=$(sed -nE 's/.*device id ([0-9]+), pci bus a1.*/\1/p' "$OUT/up.log"); B81=$(sed -nE 's/.*device id ([0-9]+), pci bus 81.*/\1/p' "$OUT/up.log"); echo "a1 = card $A1, 81 = card $B81"
L="cd $W && LD_LIBRARY_PATH=$W:/opt/rocm-6.3.3/lib timeout"
on "$L 20 ./gpu_pp setip $A1 0AFD4A70 000A350F5D60; $L 20 ./gpu_pp setip $B81 0AFD4A72 000A350F5218" | tee "$OUT/setip.log"; [ "$(grep -c 'SETIP OK' "$OUT/setip.log")" = 2 ] || { echo "PAIR RUN FAILED: setip"; exit 1; }
sleep 2; say "small pings from the host port (the cards answer, the switch learns them)"; on 'for i in 112 114; do ping -c 5 -i 0.2 -W 1 -s 56 10.253.74.$i | grep packets; done'
st() { on 'for i in 0 1; do echo "   card $i: $(tr -s " " < /sys/kernel/loom_sysfs_$i/cyt_attr_nstats | grep -E "^(ARP|ROCE|PSN|Retr|STRM)" | tr "\n" " ")"; done'; }
PORT=${PORT:-19400}
for n in 1 2 3; do say "GPU 0 (card a1) <-> GPU 1 (card 81), run $n"
    T=95 on "$L 85 ./gpu_pp $B81 1 server $PORT; echo rc \$?" > "$OUT/server_$n.log" & sp=$!; sleep 5; T=90 on "$L 80 ./gpu_pp $A1 0 127.0.0.1 $PORT; echo rc \$?" > "$OUT/client_$n.log"; wait $sp
    grep -E '^(ok|FAIL|GPU PP)' "$OUT/client_$n.log"; grep -E '^FAIL|GPU PP' "$OUT/server_$n.log"; st; PORT=$((PORT + 10)); done
