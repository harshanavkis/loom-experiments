#!/usr/bin/env bash
# 2026-12-04 (owner: "does it also happen with interrupts?"): on loom-switch-exord, the completion signalled by a
# device write instead of a register read, at 1 MiB: (1) copy 1 MiB + 8 B flag per doorbell, x3000, the flag checked
# in amy's memory (no register read); (2) VM: stock ptdma + dmatest, 1 MiB buffers, MSI-X through Loom, x1000.
set -u
C=/scratch/harshanavkis/loom-proj/Coyote; X=/home/harshanavkis/loom-experiments; J=$C/examples/jigsaw
IMG=/home/harshanavkis/coyote-bitstreams/loom-switch-exord/hw/bitstreams/cyt_top.bit
exec >> $X/jigsaw/chain_irq1m_20261204.log 2>&1
cd $C
echo "== $(date -u +%T) order 1 MiB x3000 (flag behind data, no register read)"
IMG=$IMG PARTS=ro ORDER_SIZE=1048576 ITERS=3000 $J/scripts/run_remote_ptdma.sh | grep -E 'order|flags ahead|PASS|FAIL|RUN DONE'
echo "== $(date -u +%T) VM dmatest 1 MiB buffers x1000 (interrupts)"
IMG=$IMG DT_SIZE=1048576 DT_ITERS=1000 $J/scripts/run_vm.sh dmatest | grep -E 'dmatest|interrupts forwarded|host interrupts|VM RUN DONE|FAILED'
echo "CHAIN IRQ1M DONE $(date -u +%T)"
