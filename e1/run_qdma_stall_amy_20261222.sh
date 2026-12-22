#!/usr/bin/env bash
# 2026-12-22: where do the QDMA's 7-9 cycles per C2H write go? October's test image rev2 (qdma_hw_rev2.bit, unchanged: the static's qdma_wr_wrapper +
# register slices + QDMA) on amy's U280, qdma_c2h_test.ko sweep=1: 64 B .. 4 KiB, 3 channels and 1, with the counters "a command waited for the
# QDMA" and "a data beat waited". Taken from run_qdma_rev2_amy_20261014.sh; unloads only loom_coyote (ours), leaves coyote_driver* and the V80 alone.
#   run_qdma_stall_amy_20261222.sh prog | test | unload | restore        (run on clara; restore = loom-switch-w38hdr1g through setup_loom_hosts.sh)
set -u; export LOOM_HOG="off (no hosthog for dev runs)"
C=/scratch/harshanavkis/loom-proj/Coyote; Q=/home/harshanavkis/loom-experiments/qdma_hw; BIT=$Q/qdma_hw_rev2.bit; TCL=$Q/program_loom.tcl
TK=$Q/qdma_c2h_test/qdma_c2h_test.ko; U=0000:e1:00.0; OUT=/home/harshanavkis/loom-experiments/e1/20261222_qdma_stall; mkdir -p $OUT
IMG=${IMG:-/home/harshanavkis/coyote-bitstreams/loom-switch-w38hdr1g/hw/bitstreams/cyt_top.bit}
on() { timeout ${T:-300} ssh -o BatchMode=yes -o ConnectTimeout=15 -n amy "$1"; }
case ${1:-} in
prog)
    [ "$(md5sum < $BIT | cut -c1-8)" = 3f32a969 ] || { echo "unexpected $BIT"; exit 1; }
    on "who; lsmod | grep -E 'coyote|ptdma|qdma'; lspci -nn -s $U; pgrep -af 'hw_server|vivado' " | tee $OUT/amy_before.txt
    [ "$(on "awk '\$1 == \"loom_coyote\" {print \$3}' /proc/modules")" = 0 ] || { echo "loom_coyote is in use (or not loaded) on amy: stop"; exit 1; }
    pgrep=$(on "pgrep -x hw_server"); [ -z "$pgrep" ] || { echo "a hw_server runs on amy ($pgrep): stop"; exit 1; }
    echo "== $(date +%T) unload loom_coyote, U280 off the bus, JTAG"
    T=900 on "sudo rmmod loom_coyote && echo 1 | sudo tee /sys/bus/pci/devices/$U/remove >/dev/null && \
        xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $TCL -tclargs $BIT 'xcu280*'\" 2>&1 \
        | grep -E 'SELECTED|PROGRAMMED|ERROR'" | tee $OUT/program.log
    grep -q '^PROGRAMMED:' $OUT/program.log || { echo "PROGRAMMING FAILED"; exit 1; }
    sleep 15
    on "echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 3; lspci -nn -s $U; sudo lspci -vv -s $U" > $OUT/after_prog.txt
    head -1 $OUT/after_prog.txt; grep -E 'LnkSta:|Region' $OUT/after_prog.txt | sed 's/^/   /'
    if grep -q '10ee:9f3f' $OUT/after_prog.txt && grep -q 'Region 4' $OUT/after_prog.txt && ! grep -qE 'unassigned' $OUT/after_prog.txt; then echo "PROG OK"
    else echo "NO 9f3f (or BARs unassigned) AFTER RESCAN: warm reboot needed"; exit 2; fi ;;
test)
    [ "$(modinfo -F vermagic $TK | cut -d' ' -f1)" = "$(on 'uname -r')" ] || { echo "module / kernel differ"; exit 1; }
    on "lspci -nn -s $U" | grep -q '10ee:9f3f' || { echo "not the test image"; exit 1; }
    tag=run_$(date +%H%M%S); on "echo 'qdma_c2h_test_marker $tag' | sudo tee /dev/kmsg >/dev/null"
    echo "== $(date +%T) insmod ${TARGS:-sweep=1} ($tag)"
    T=180 on "sudo timeout 150 insmod $TK ${TARGS:-sweep=1}" > $OUT/$tag.insmod 2>&1; echo "   insmod rc=$?"
    on "sudo dmesg" | awk -v t="qdma_c2h_test_marker $tag" 'index($0, t) {p=1} p' > $OUT/$tag.dmesg; ln -sf $tag.dmesg $OUT/last.dmesg
    grep -E 'FAIL|TIMEOUT|STUCK|DONE|not granted|BUG|Oops|AER' $OUT/$tag.dmesg | sed 's/^.*qdma_c2h_test: /   /' | head -20
    grep -c 'RESULT.*PASS' $OUT/$tag.dmesg ;;
unload)
    grep -q 'STUCK' $OUT/last.dmesg 2>/dev/null && { echo "STUCK transfer: not unloading"; exit 1; }
    T=60 on "sudo timeout 30 rmmod qdma_c2h_test; lsmod | grep -c '^qdma_c2h_test '" ;;
restore)
    T=1800 $C/scripts/fpga/setup_loom_hosts.sh $IMG none amy > $OUT/restore.log 2>&1; grep -E '^SETUP|FAILED|warm reboot' $OUT/restore.log ;;
*) sed -n '2,7p' $0; exit 1 ;;
esac
