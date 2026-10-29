#!/usr/bin/env bash
# 2026-10-13 soft QDMA 5.0 hardware test on amy's U280 (qdma_hw: QDMA example, device 10ee:9f3f, BAR4 = AXI bridge
# master -> always-ready sink + counters, axib_sink_cnt.sv). Question: does QDMA's bridge take 256 B writes without
# XDMA's +1 idle cycle per TLP (XDMA: 6.00 cyc per 256 B = 10.66 GB/s)? PASS = >= 12.2 GB/s and <= 5.24 cyc/256 B.
# Sender = AMD PTDMA on amy (ptdma_bw.ko, host DRAM -> BAR4), 1/4/8 channels, 64 MiB x3, 1 MiB descriptors.
#   run_qdma_hw_amy_20261013.sh prog      program the test image over JTAG, rescan; exit 2 = no 9f3f (warm reboot)
#   run_qdma_hw_amy_20261013.sh measure   MEM on, counter page check, PTDMA 1/4/8 into BAR4 + counters per run
#   run_qdma_hw_amy_20261013.sh restore   standard U280 (images.sh, V80 '-'), CONTROL: same PTDMA runs into the
#                                         XDMA uwin (BAR4 + 128 MiB, no window = ingress drops), sanity discard
# Output: e1/20261013_qdma_hw/ (OUT env overrides). Run on clara, in tmux.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; source /home/harshanavkis/loom-experiments/images.sh
Q=/home/harshanavkis/loom-experiments/qdma_hw          # shared home: bitstream + helpers seen by amy
BIT=$Q/qdma_hw_sink.bit; CNT=$Q/axib_cnt.py; TCL=$Q/program_loom.tcl
K=/home/harshanavkis/loom-experiments/ptdma_bw/ptdma_bw.ko
CE=$C/examples/loom_ce/sw/build
NUMA="/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1"
U=0000:e1:00.0
OUT=${OUT:-/home/harshanavkis/loom-experiments/e1/20261013_qdma_hw}; mkdir -p $OUT
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
on() { ssh -o ConnectTimeout=15 -n amy.dos.cit.tum.de "$1"; }

ptdma() {   # ptdma <tag> <dst_phys> <nchan>: one ptdma_bw run on amy, its kernel lines to $OUT/<tag>.dmesg
    local tag=$1 dst=$2 n=$3 t=qh_$(date +%s)_$1
    [ "$(on "lsmod | command grep -c '^ptdma_bw '")" = 0 ] || { echo "ptdma_bw still loaded on amy: STOP"; exit 1; }
    on "sudo timeout 120 insmod $K allow_write=1 dst_phys=$dst nchan=$n numa=1 size=67108864 chunk=1048576 iters=3 tag=$t" \
        > $OUT/$tag.insmod 2>&1
    on "sudo dmesg" | awk -v t="start $t:" 'index($0, t) {p=1} p && /ptdma_bw/' > $OUT/$tag.dmesg
    echo "   $tag: $(grep -E 'SUMMARY' $OUT/$tag.dmesg | sed 's/.*GB\/s/GB\/s/')"
    grep -E 'rror|FAIL|timed out|STAYING' $OUT/$tag.dmesg | head -3 | sed 's/^/   ! /'
    [ "$(on "lsmod | command grep -c '^ptdma_bw '")" = 0 ] || { echo "ptdma_bw STAYED LOADED (DMA stuck): STOP"; exit 1; }
}

case ${1:-} in
prog)
    VM=$(modinfo -F vermagic $K | cut -d' ' -f1); KR=$(on "uname -r")
    [ "$VM" = "$KR" ] || { echo "ptdma_bw.ko is for $VM, amy runs $KR"; exit 1; }
    [ -f $BIT ] || { echo "no $BIT"; exit 1; }
    md5sum $BIT | tee $OUT/bit.md5
    on "who; lsmod | command grep -E '^(coyote|ptdma)'; lspci -nn -s $U" | tee $OUT/amy_before.txt
    echo "== $(date +%T) amy: U280 driver out, card off the bus, JTAG program $BIT"
    on "sudo pkill -u harshanavkis -x hw_server; lsmod | command grep -q '^coyote_driver ' && sudo rmmod coyote_driver; \
        [ -e /sys/bus/pci/devices/$U ] && echo 1 | sudo tee /sys/bus/pci/devices/$U/remove >/dev/null; \
        xilinx-shell -c \"export LM_LICENSE_FILE=/share/xilinx/Xilinx.lic; cd $Q && vivado -mode batch -nolog -nojournal -notrace -source $TCL -tclargs $BIT 'xcu280*'\" 2>&1 \
        | command grep -E 'SELECTED|PROGRAMMED|ERROR'" | tee $OUT/program.log
    grep -q '^PROGRAMMED:' $OUT/program.log || { echo "PROGRAMMING FAILED"; exit 1; }
    echo "== $(date +%T) link retrain 15 s, rescan"
    sleep 15
    on "echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null; sleep 3; lspci -nn -s $U; sudo lspci -vv -s $U" > $OUT/after_prog.txt
    head -1 $OUT/after_prog.txt
    if grep -q '10ee:9f3f' $OUT/after_prog.txt; then
        grep -E 'LnkSta:|Region' $OUT/after_prog.txt | sed 's/^/   /'; echo "PROG OK"
    else
        echo "NO 9f3f AFTER RESCAN: warm reboot needed"; exit 2
    fi ;;
measure)
    on "lspci -nn -s $U" | grep -q '10ee:9f3f' || { echo "amy's U280 is not the 9f3f test image"; exit 1; }
    on "sudo lspci -vv -s $U" > $OUT/lspci_measure.txt
    grep -E 'LnkSta:|Region 4|MaxPayload|MaxReadReq' $OUT/lspci_measure.txt | sed 's/^/   /'
    on "sudo setpci -s $U COMMAND=0x0006"
    BAR4=$(on "sed -n 5p /sys/bus/pci/devices/$U/resource" | cut -d' ' -f1)
    echo "   BAR4 $BAR4"
    on "sudo python3 $CNT --bdf $U" | tee $OUT/cnt_idle.txt | head -3 || exit 1
    grep -q '^magic' $OUT/cnt_idle.txt || { echo "counter page not readable: STOP"; exit 1; }
    for n in 1 4 8; do
        on "sudo python3 $CNT --bdf $U --clear" > /dev/null
        ptdma qdma_ch$n $BAR4 $n
        on "sudo python3 $CNT --bdf $U" > $OUT/cnt_qdma_ch$n.txt
        grep -E '^(aw|w_last|bytes|gap4|gap5|gap6|gap_ge16|w_bubble|outst_max) |busy gaps|mean burst|over the span' \
            $OUT/cnt_qdma_ch$n.txt | sed 's/^/      /'
    done
    echo "MEASURE DONE" ;;
restore)
    echo "== $(date +%T) amy: standard U280 $U280_LOOM (V80 '-')"
    for try in 1 2; do
        $C/scripts/fpga/setup_loom_hosts.sh $U280_LOOM - amy > $OUT/restore_try$try.log 2>&1
        grep -q '^SETUP OK' $OUT/restore_try$try.log && break
    done
    grep -E '^SETUP|FAILED|warm reboot' $OUT/restore_try*.log | sed 's/^/   /'
    grep -q '^SETUP OK' $OUT/restore_try$try.log || { echo "RESTORE FAILED"; exit 1; }
    BAR4=$(on "sed -n 5p /sys/bus/pci/devices/$U/resource" | cut -d' ' -f1)
    UWIN=$(printf '0x%x' $((BAR4 + 0x8000000)))
    echo "== $(date +%T) CONTROL: PTDMA into the XDMA uwin $UWIN (BAR4 $BAR4 + 128 MiB, no window: ingress drops)"
    for n in 1 4 8; do ptdma xdma_ch$n $UWIN $n; done
    echo "== $(date +%T) sanity: ce_local --discard 3 16 MiB on amy (standard 10.63-10.64)"
    on "cd $CE && sudo timeout 60 $NUMA ./ce_local --discard 3 16777216" > $OUT/discard_sanity.log 2>&1
    echo "   rc=$? $(grep -E '^discard:|FAIL|rror' $OUT/discard_sanity.log)"
    echo "RESTORE DONE" ;;
*) sed -n '2,12p' $0; exit 1 ;;
esac
