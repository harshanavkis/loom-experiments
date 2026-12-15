#!/usr/bin/env bash
# Jigsaw on Loom between two HACC servers: a VM on <vmhost> uses a PTDMA engine of <devhost> through the U55Cs. No root beyond
# what HACC allows: sudo only for modprobe, dmesg, lspci -vv and tee to the device's driver_override, reset_method,
# driver/unbind and to drivers_probe (asked for 2026-12-15); needs group kvm on both, rw on /dev/vfio/<group>.
#
#   hacc/vm_pair.sh check|copy|run|clean <vmhost> <devhost>          (from clara, in tmux, inside the booking)
#
#   Order: END=HH:MM PAGES=16 loom_pair.sh check + up <vmhost> <devhost>   (cards, driver, 1 GiB pages)
#          vm_pair.sh check, copy, run (MODE=lspci|regs|dmatest, repeat as needed), clean
#          END=HH:MM loom_pair.sh down <vmhost> <devhost>                  (cards back; always)
#   check  read-only: groups, /dev/kvm, IOMMU, the engine's IOMMU group, sudo rules, free pages
#   copy   the VM folder (make_vm_bundle.sh) to $W on both, checked by md5
#   run    engine -> vfio-pci, remote_ptdma on devhost, loom_vfu + QEMU on vmhost, logs to $OUT, engine -> its driver
#   clean  engine back if needed, our programs stopped, $W removed
#   env: MODE (dmatest), DT_SIZE DT_ITERS DT_THREADS, RAM_MB (1024, whole GiB), CPUS, BDF (0000:c9:00.2: on hacc-u55c the same
#        root complex as the U55C), DEVIP (devhost's address for the control connection; default its first one)
set -uo pipefail
CMD=${1:?usage}; A=${2:?vmhost}; B=${3:?devhost}
BUNDLE=${BUNDLE:-/scratch/harshanavkis/loom-proj/hacc-vm}; W=/tmp/hunnibhavi_vm
BDF=${BDF:-0000:c9:00.2}; MODE=${MODE:-dmatest}; RAM_MB=${RAM_MB:-1024}; CPUS=${CPUS:-2}; PORT=${PORT:-22400}; VMT=${VMT:-300}
OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M%S)_vm_${CMD}_${A}_$B}; mkdir -p "$OUT"
D=/sys/bus/pci/devices/$BDF
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
clean() { tr -d '\r' | sed 's/\x1b\[[0-9;?]*[a-zA-Z]//g' | grep -avE '^\||^\+-|Ubuntu 22.04 \(x86_64\)|^Connection to .* closed|^$'; }
on()  { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 | clean; }
onlive() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1; }   # unfiltered: run polls these logs, a filter would hold lines back
ont() { timeout --foreground "${T:-60}" ssh -tt -o BatchMode=yes -o ConnectTimeout=20 "$1" "$2" 2>&1 < /dev/null | clean; }   # sudo needs a tty

check() {
    local bad=0; say "check"
    on $A 'echo "vmhost $(hostname) kernel $(uname -r) groups $(id -nG)"; [ -w /dev/kvm ] && echo KVM_OK; [ "$(cat /sys/kernel/mm/hugepages/hugepages-1048576kB/free_hugepages)" -ge '$((RAM_MB / 1024 + 3))' ] && echo PAGES_OK; [ -w /dev/loom_fpga_0_v0 ] && echo LOOM_OK' | tee "$OUT/check_$A.log"
    on $B 'echo "devhost $(hostname) kernel $(uname -r) groups $(id -nG) memlock $(ulimit -l)"; D='$D'; echo "$(basename $D) $(cat $D/vendor):$(cat $D/device) driver $(basename "$(readlink $D/driver)") reset [$(cat $D/reset_method)]"
        G=$(readlink -f $D/iommu_group) && echo "IOMMU group $(basename $G): $(ls $G/devices | tr "\n" " ")"; [ "$(ls $G/devices 2>/dev/null | wc -l)" = 1 ] && echo GROUP_OK; id -nG | grep -qw kvm && echo KVMGROUP_OK; [ -w /dev/loom_fpga_0_v0 ] && echo LOOM_OK' | tee "$OUT/check_$B.log"
    ont $B 'sudo -n -l' > "$OUT/sudo_$B.log"
    if ! grep -qE 'NOPASSWD: ALL' "$OUT/sudo_$B.log"; then
        for w in driver_override reset_method driver/unbind drivers_probe; do grep -q "$w" "$OUT/sudo_$B.log" || { echo "CHECK FAILED $B: sudo does not allow tee to $w"; bad=1; }; done; fi
    for w in KVM_OK PAGES_OK LOOM_OK; do grep -q "^$w" "$OUT/check_$A.log" || { echo "CHECK FAILED $A: no $w"; bad=1; }; done
    for w in GROUP_OK KVMGROUP_OK LOOM_OK; do grep -q "^$w" "$OUT/check_$B.log" || { echo "CHECK FAILED $B: no $w"; bad=1; }; done
    return $bad
}
copy_one() {
    tar -C "$BUNDLE" -czf - . | timeout 400 ssh -o BatchMode=yes "$1" "rm -rf $W && mkdir -m 700 $W && tar -C $W -xzf -" 2> /dev/null
    T=120 on $1 "cd $W && md5sum -c --quiet MD5 && echo COPY_OK; for b in bin/*; do ldd \$b | grep 'not found'; done; $W/bin/qemu-system-x86_64 --version | head -1" > "$OUT/copy_$1.log"
    sed "s/^/   $1: /" "$OUT/copy_$1.log"; grep -q '^COPY_OK' "$OUT/copy_$1.log"
}
copy() { say "copy $(head -1 $BUNDLE/VERSION)"; local a b; copy_one $A & a=$!; copy_one $B & b=$!; wait $a; a=$?; wait $b; b=$?; [ $a = 0 ] && [ $b = 0 ]; }

bind() {   # PTDMA's DMA breaks after a function-level reset, which vfio does on open: its reset methods off first
    ont $B 'sudo -n modprobe vfio-pci; echo | sudo -n tee '$D'/reset_method > /dev/null; echo vfio-pci | sudo -n tee '$D'/driver_override > /dev/null
        [ -e '$D'/driver ] && echo '$BDF' | sudo -n tee '$D'/driver/unbind > /dev/null; echo '$BDF' | sudo -n tee /sys/bus/pci/drivers_probe > /dev/null; sleep 1
        G=/dev/vfio/$(basename "$(readlink '$D'/iommu_group)"); echo "driver $(basename "$(readlink '$D'/driver)"), reset [$(cat '$D'/reset_method)], $(ls -l $G)"
        [ "$(basename "$(readlink '$D'/driver)")" = vfio-pci ] && [ -z "$(cat '$D'/reset_method)" ] && [ -w $G ] && echo BIND_OK' | tee "$OUT/bind.log"
    grep -q '^BIND_OK' "$OUT/bind.log"
}
release() {
    ont $B 'echo | sudo -n tee '$D'/driver_override > /dev/null; [ "$(basename "$(readlink '$D'/driver)")" = vfio-pci ] && echo '$BDF' | sudo -n tee '$D'/driver/unbind > /dev/null
        [ -e '$D'/driver ] || echo '$BDF' | sudo -n tee /sys/bus/pci/drivers_probe > /dev/null; echo default | sudo -n tee '$D'/reset_method > /dev/null; echo "'$BDF' -> $(basename "$(readlink '$D'/driver)"), reset [$(cat '$D'/reset_method)]"'
}
stop() { for h in $A $B; do on $h 'for p in qemu-system-x86 loom_vfu remote_ptdma; do pkill -u $(id -u) -x $p; done; true'; done; }
run() {
    local ip rp ap at=$((VMT + 120)) ram
    ip=${DEVIP:-$(on $B 'hostname -I' | awk '{print $1}')}; cp $BUNDLE/VERSION "$OUT/"
    say "engine $BDF of $B -> vfio-pci"; bind || { echo "VM FAILED: bind"; release; return 1; }
    ont $B 'sudo -n lspci -vv' | awk -v d="${BDF#0000:}" 'index($0, d) == 1 {f = 1} /^[0-9a-f]+:/ && index($0, d) != 1 {f = 0} f' > "$OUT/lspci_dev.log"
    grep -q '10BitTagReq+' "$OUT/lspci_dev.log" && echo "WARNING: the engine's 10-bit tags are on; the U55C cannot complete them (needs setpci)"
    for h in $A $B; do ont $h 'sudo -n dmesg | tail -1' > "$OUT/mark_$h.log"; done
    say "agents ($A -> $ip:$PORT)"
    T=$((at + 20)) onlive $B "cd $W && stdbuf -oL timeout $at bin/remote_ptdma --dev --vm --pci $BDF --port $PORT --ra on" > "$OUT/dev.log" & rp=$!
    sleep 4
    T=$((at + 20)) onlive $A "cd $W && stdbuf -oL timeout $at bin/loom_vfu --rose $ip --port $PORT --sock $W/vfu.sock --ram-mb $RAM_MB" > "$OUT/vfu.log" & ap=$!
    for i in $(seq 1 90); do grep -qE 'vfu: listening|FAIL' "$OUT/vfu.log" && break; { kill -0 $ap && kill -0 $rp; } 2> /dev/null || break; sleep 1; done
    ram=$(sed -n 's/^vfu: guest RAM file //p' "$OUT/vfu.log")
    if grep -q 'vfu: listening' "$OUT/vfu.log"; then
        say "VM, mode $MODE, $RAM_MB MiB"
        T=$((VMT + 20)) onlive $A "cd $W && timeout $VMT bin/qemu-system-x86_64 -L share/qemu -name loomvm -nodefaults -display none -no-reboot -machine q35,accel=kvm,memory-backend=mem,max-ram-below-4g=2G \
            -cpu host -smp $CPUS -m ${RAM_MB}M -object memory-backend-file,id=mem,size=${RAM_MB}M,mem-path=$ram,share=on \
            -device '{\"driver\":\"vfio-user-pci\",\"rombar\":0,\"socket\":{\"type\":\"unix\",\"path\":\"$W/vfu.sock\"}}' -kernel guest/bzImage -initrd guest/initrd.cpio.gz -serial stdio \
            -append 'console=ttyS0 panic=-1 jig=$MODE dt_iters=${DT_ITERS:-1000} dt_size=${DT_SIZE:-16384} dt_threads=${DT_THREADS:-1}' < /dev/null" > "$OUT/guest.log"
    else echo "VM FAILED: loom_vfu"; tail -n 5 "$OUT/vfu.log"; tail -n 5 "$OUT/dev.log"; stop; fi
    wait $ap; wait $rp; say "engine back"; release | tee "$OUT/release.log"
    for h in $A $B; do ont $h 'sudo -n dmesg' | awk -v m="$(sed -nE 's/^\[ *([0-9.]+)\].*/\1/p' "$OUT/mark_$h.log" | tail -1)" '{t = $0; sub(/^\[ */, "", t); sub(/\].*/, "", t); if (t + 0 > m + 0) print}' > "$OUT/dmesg_$h.log"
        grep -iE 'AMD-Vi|IO_PAGE_FAULT|AER|BUG|Oops' "$OUT/dmesg_$h.log" | head -5 | sed "s/^/   $h: /"; done
    grep -aE 'guest: (pci  0x1022|BAR2|done)|dmatest.*summary|panic' "$OUT/guest.log"; grep -aE 'MISMATCH|FAIL' "$OUT/vfu.log" "$OUT/dev.log"
    if grep -aq 'guest: done' "$OUT/guest.log" && ! grep -aqE '[1-9][0-9]* MISMATCH|FAIL' "$OUT/vfu.log" && grep -q 'DEV VM DONE' "$OUT/dev.log" &&
        { [ $MODE != dmatest ] || grep -aqE 'summary [0-9]+ tests, 0 failures' "$OUT/guest.log"; }; then echo "VM PASS ($MODE)"; else echo "VM FAILED ($MODE)"; return 1; fi
}
wipe() { say "clean"; stop; on $B "readlink $D/driver" | grep -q vfio-pci && release; for h in $A $B; do on $h "rm -rf $W; ls -d $W 2>&1 | grep -v 'No such'; echo '$h clean'"; done; }

R=0
case $CMD in check) check || R=1 ;; copy) copy || R=1 ;; run) run || R=1 ;; clean) wipe || R=1 ;; *) echo "unknown command $CMD"; R=2 ;; esac
say "VMPAIR $CMD $([ $R = 0 ] && echo DONE || echo FAILED) ($OUT)"; exit $R
