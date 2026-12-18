#!/usr/bin/env bash
# The network card's side of a fair comparison with Loom (2026-12-18), on hacc-gpu-u55c-01, no U55C set-up (the cards stay on their default shell):
#   1. facts: which ConnectX, firmware, how GPUs and card sit on PCIe (does GPU-initiated networking (rocSHMEM GDA) have a chance here?)
#   2. the card's floor: perftest ib_write_lat / ib_write_bw, both ends on this server (the card turns the traffic around), host memory, then GPU memory if perftest can
#   3. RCCL over the card with GPUDirect forced on (NCCL_NET_GDR_LEVEL=SYS; in the 12-17 runs RCCL turned it off, "distance 6 > 4", and copied through host memory)
#   bash nic_floor.sh      (OUT= run folder; RCCL_ONLY=1 = only 3; RCCL_RUNS="<name> <settings>;<name> <settings>" = other RCCL settings)
set -uo pipefail
G=hacc-gpu-u55c-01; GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; W=/tmp/hunnibhavi_nic; OUT=${OUT:-$HOME/loom-experiments/hacc/$(date -u +%Y%m%d_%H%M)_nic}; mkdir -p "$OUT"
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
on() { timeout --foreground "${T:-60}" ssh -n -o BatchMode=yes -o ConnectTimeout=20 $G "$1" 2>&1 | tr -d '\r' | grep -vE '^\||^\+-|Ubuntu 22.04 \(x86_64\)|^$'; }
on "mkdir -p $W && chmod 700 $W" > /dev/null; scp -q -o BatchMode=yes $GST/rccl_check $G:$W/ 2> /dev/null || echo "copy failed"
[ -z "${RCCL_ONLY:-}" ] && { say "1. the card and the PCIe layout"
on 'ibv_devinfo -d mlx5_0 | grep -E "fw_ver|vendor_part_id|board_id|link_layer|state|active_mtu"; cat /sys/class/infiniband/mlx5_0/device/numa_node | sed "s/^/NIC numa node /"
    for d in /sys/class/drm/card*/device; do [ -f $d/numa_node ] && echo "$(basename $(readlink -f $d)) GPU? $(cat $d/vendor $d/device | tr "\n" " ") numa $(cat $d/numa_node)"; done
    N=$(basename $(readlink -f /sys/class/infiniband/mlx5_0/device)); echo "NIC at $N: $(lspci -s $N | cut -c1-90)"; lspci -vv -s $N 2>/dev/null | grep -E "LnkSta:|ACSCtl" | head -3
    for b in 03:00.0 25:00.0; do echo "GPU $b path: $(readlink -f /sys/bus/pci/devices/0000:$b)"; done; echo "NIC path: $(readlink -f /sys/class/infiniband/mlx5_0/device)"
    which ib_write_lat ib_write_bw; ib_write_lat --help 2>&1 | grep -iE "rocm|cuda|dmabuf" | head -5; lsmod | grep -E "^(amdgpu|ib_core|mlx5_ib|peer)" | cut -c1-40' | tee "$OUT/facts.txt"; }
pt() { # pt <name> <tool> <extra options>: both ends on this server
    local p=$((18600 + RANDOM % 400)); say "2. $1"
    T=120 on "timeout 100 $2 -d mlx5_0 -x 3 -F -p $p $3 > $W/$1.server 2>&1 & sleep 2; timeout 95 $2 -d mlx5_0 -x 3 -F -p $p $3 127.0.0.1 2>&1; wait; echo rc \$?" > "$OUT/$1.log"
    grep -E '^ *[0-9]+ +[0-9]+ ' "$OUT/$1.log" | head -30; grep -iE 'error|fail|rc [1-9]' "$OUT/$1.log" | head -3; }
[ -z "${RCCL_ONLY:-}" ] && {
pt lat_host ib_write_lat "-a -n 2000"
pt bw_host ib_write_bw "-a -n 2000 --report_gbits"
if grep -qi rocm "$OUT/facts.txt"; then pt lat_gpu ib_write_lat "-a -n 2000 --use_rocm=0"; pt bw_gpu ib_write_bw "-a -n 2000 --report_gbits --use_rocm=0"; else say "perftest without ROCm: no GPU-memory floor"; fi; }
RENV="HSA_FORCE_FINE_GRAIN_PCIE=1 NCCL_SOCKET_IFNAME=lo NCCL_SHM_DISABLE=1 NCCL_MAX_NCHANNELS=1 NCCL_MAX_P2P_NCHANNELS=1 NCCL_DEBUG=INFO NCCL_DEBUG_SUBSYS=INIT,NET NCCL_P2P_DISABLE=1 NCCL_IB_HCA=mlx5_0 NCCL_IB_GID_INDEX=3"
IFS=';' read -ra RUNS <<< "${RCCL_RUNS:-gdr NCCL_NET_GDR_LEVEL=SYS;nogdr NCCL_NET_GDR_LEVEL=LOC}"
for x in "${RUNS[@]}"; do set -- $x; n=$1; shift; set -- "$n" "$*"; P=$((19700 + RANDOM % 200)); say "3. RCCL over the card, $1 ($2)"
    T=200 on "cd $W && LD_LIBRARY_PATH=/opt/rocm-6.3.3/lib timeout 180 env $RENV $2 ./rccl_check 0 127.0.0.1 $P 67108864; echo rc \$?" > "$OUT/rccl_$1.rank0.log" & sp=$!; sleep 1
    T=200 on "cd $W && LD_LIBRARY_PATH=/opt/rocm-6.3.3/lib timeout 180 env $RENV $2 ./rccl_check 1 127.0.0.1 $P 67108864; echo rc \$?" > "$OUT/rccl_$1.rank1.log"; wait $sp
    echo "   GPUDirect: $(grep -hoE 'GPU Direct RDMA (Enabled|Disabled)' "$OUT/rccl_$1.rank0.log" | sort | uniq -c | tr -s ' ' | tr '\n' ';')  $(grep -h 'RCCL CHECK' "$OUT/rccl_$1".rank?.log | tr '\n' ' ')"
    grep -E '^ok   (send 0 -> 1|all-reduce float)' "$OUT/rccl_$1.rank0.log" | sed -E 's/: wrong values 0 in [0-9]+ rounds//' | cut -c1-90; done
on "rm -rf $W"; say "NIC FLOOR END ($OUT)"
