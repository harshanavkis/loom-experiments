#!/usr/bin/env bash
# ptq_bench on one host (host DRAM -> host DRAM through one PTDMA engine under ptdma_q), under hosthog.
#   run_ptq_local.sh <host> [bdf] [ptq_bench args...]
set -u
H=$1; B=${2:-0000:e8:00.2}; shift; [ $# -gt 0 ] && shift
REPO=/scratch/harshanavkis/loom-proj/Coyote
source $REPO/scripts/fpga/hosthog_loom.sh
D=$HOME/loom-experiments/ptdma_q
r() { timeout ${T:-120} ssh -o ConnectTimeout=15 -n $H.dos.cit.tum.de "$1"; }
hog_claim 20 $H || { echo "PTQ RUN FAILED: hosthog"; exit 1; }
echo "== $(date -u +%H:%M:%S) $H claim $B"
r "$D/ptq_claim.sh claim $B" || { echo "PTQ RUN FAILED: claim"; r "$D/ptq_claim.sh release $B"; exit 1; }
DEV=/dev/ptq_$(echo $B | tr ':.' '__')
echo "== $(date -u +%H:%M:%S) bench"
N="${NUMA:-/nix/store/4sjg21zq04394ci22lj67vgpw7ykw9bg-numactl-2.0.18/bin/numactl -N 1 -m 1}"   # the engine is on node 1 (2026-10-19 16:15)
T=600 r "$N $D/ptq_bench --dev $DEV $*"; rc=$?
echo "== $(date -u +%H:%M:%S) bench rc=$rc; release"
r "$D/ptq_claim.sh release $B"
r "sudo dmesg | grep -iE 'ptdma_q|ptdma|AMD-Vi|IO_PAGE_FAULT' | tail -12"
echo "PTQ RUN DONE rc=$rc"
