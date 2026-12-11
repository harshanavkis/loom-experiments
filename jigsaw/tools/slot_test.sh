#!/usr/bin/env bash
# Which rose slot can hold the H200 (2026-12-11, before the GPU moves in): a PTDMA engine on each root complex stands
# in for a device in that root's slots. Each runs run_vm.sh dmatest (1 GiB guest on amy, 1,000 copies of 1 MiB, 1 thread):
# the engine reads and writes the guest's RAM through rose's U280 BAR (peer to peer), its MSI-X writes go there too.
#   e9:00.2 root e0 (the U280's own root, SLOT1; reference)  c2:00.2 root c0 (SLOT2, SLOT5)  a1:00.2 root a0 (SLOT4)
#   41:00.2 root 40 (SLOT8, the other socket)
# rose's kernel log is checked for IOMMU faults after each run. Usage: slot_test.sh [BDF ...]
set -u
J=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/jigsaw/scripts
export LOOM_HOG="off (no hosthog for dev runs)"
BDFS=${*:-0000:e9:00.2 0000:c2:00.2 0000:a1:00.2 0000:41:00.2}
for b in $BDFS; do
    n0=$(timeout 20 ssh -o ConnectTimeout=10 -n rose.dos.cit.tum.de "sudo dmesg | wc -l")
    echo "== $(date -u +%T) SLOT TEST $b"
    (cd $J && BDF=$b DT_SIZE=1048576 DT_ITERS=1000 DT_THREADS=1 ./run_vm.sh dmatest) > /tmp/hvub-watch/slot_$b.log 2>&1
    rc=$?
    d=$(grep -o '/home/harshanavkis/loom-experiments/jigsaw/[0-9_]*_vm_dmatest' /tmp/hvub-watch/slot_$b.log | tail -1)
    res=$(grep -hoE 'summary [0-9]+ tests, [0-9]+ failures [0-9.]+ iops [0-9]+ KB/s|VM FAILED.*|[0-9]+ ok, [0-9]+ MISMATCH|interrupts forwarded [0-9]+' /tmp/hvub-watch/slot_$b.log | sort -u | tr '\n' ' ')
    flt=$(timeout 20 ssh -o ConnectTimeout=10 -n rose.dos.cit.tum.de "sudo dmesg | tail -n +$((n0 + 1)) | grep -cE 'IO_PAGE_FAULT|AMD-Vi|DMAR|ptdma.*(error|timeout)'")
    echo "SLOT RESULT $b rc $rc dir ${d:-none}: ${res:-no result}| rose IOMMU/ptdma errors: ${flt:-?}"
    [ -n "$d" ] && cp /tmp/hvub-watch/slot_$b.log $d/slot_test.log
done
echo "SLOT TEST DONE $(date -u +%T)"
