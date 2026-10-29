#!/usr/bin/env bash
# 2026-10-11: AMD PTDMA (the CPU's DMA engines) on rose: (1) host DRAM -> host DRAM with 1/4/8 engines on the cards'
# socket (can PTDMA push ~11 GB/s? go/no-go for PTDMA as Loom's copy engine with host DRAM as the source), (2) the
# V80's window -> host DRAM (a host-side reader of V80 memory; peer RDMA reads of it are capped at 3.7 GB/s).
# ~/loom-experiments/ptdma_bw/ptdma_bw.ko runs one test per insmod and fails init with -EAGAIN on purpose.
# Waits for the V80 read test (run_v80_read_newimg_20261011.sh). Owner approved loading the module.
#   bash ~/loom-experiments/e1/run_ptdma_20261011.sh     (on clara, in tmux) -> e1/<time>_ptdma/
OUT=/home/harshanavkis/loom-experiments/e1/$(date -u +%Y%m%d_%H%M)_ptdma; mkdir -p $OUT
K=/home/harshanavkis/loom-experiments/ptdma_bw/ptdma_bw.ko
WIN=0x58128000000   # rose: V80 BAR4 0x58120000000 + 0x08000000 (the user data window, 128 MiB)
while pgrep -f '^bash /home/harshanavkis/loom-experiments/e1/run_v80_read_newimg_20261011\.sh' >/dev/null; do sleep 15; done
for s in $(ls -t /run/user/$(id -u)/vscode-ssh-auth-sock-* $HOME/.ssh/agent/s.* 2>/dev/null); do
    SSH_AUTH_SOCK=$s timeout 5 ssh-add -l >/dev/null 2>&1 && { export SSH_AUTH_SOCK=$s; break; }; done
md5sum $K | tee $OUT/binaries.md5
on() { ssh -o ConnectTimeout=15 -n rose.dos.cit.tum.de "$1"; }
echo "rose: $(on 'lsmod | grep -E "^(ptdma|coyote)" | cut -d" " -f1 | tr "\n" " "; sed -n 5p /sys/bus/pci/devices/0000:c1:00.0/resource')"
for case in "h2h_1 nchan=1" "h2h_4 nchan=4" "h2h_8 nchan=8" "v80_1 nchan=1 src_phys=$WIN" "v80_4 nchan=4 src_phys=$WIN" "v80_8 nchan=8 src_phys=$WIN"; do
    set -- $case; tag=$1; shift
    n=$(on "sudo dmesg | wc -l")
    on "sudo timeout 120 insmod $K numa=1 $*; echo insmod exit \$?" > $OUT/$tag.insmod 2>&1
    on "sudo dmesg | tail -n +$((n + 1))" > $OUT/$tag.dmesg 2>&1
    echo "ptdma $tag ($*): $(grep -hE 'SUMMARY|STAYING|error|PTDMA error|no free' $OUT/$tag.dmesg | sed 's/.*ptdma_bw: //' | tr '\n' ' ') [$(tail -1 $OUT/$tag.insmod)]"
    grep -q STAYING $OUT/$tag.dmesg && { echo "a DMA did not finish: stopping (module stays loaded on rose)"; break; }
done
echo "ptdma: done $(date -Is) $OUT"
