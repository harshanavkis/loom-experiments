#!/usr/bin/env bash
# GPU-only test on HACC's V80 servers (2026-12-19): read-only survey (NUMA node and root complex of every FPGA and GPU, GPU links), then
# gpu_p2p_local two <a> <b> for every GPU pair: does a GPU take in data more slowly while it also sends (README 3.13)? No FPGA, no driver touched.
#   OUT=<dir> bash v80_p2p.sh hacc-gpu-v80-01 hacc-gpu-v80-03
set -uo pipefail
GST=/scratch/harshanavkis/loom-proj/hacc-gpu-stage; W=/tmp/hunnibhavi_p2p; OUT=${OUT:?OUT=dir}; mkdir -p "$OUT"; H=$(dirname "$0")/..
O=(-o BatchMode=yes -o ConnectTimeout=20)
for G in "$@"; do
  echo "== $(TZ=Europe/Zurich date +%T) $G"
  timeout 30 ssh -n "${O[@]}" $G "mkdir -p $W && chmod 700 $W" 2>&1 | grep -v '^[|+]' | grep -E 'FAIL|denied|booking' && { echo "NO LOGIN on $G"; continue; }
  scp -q "${O[@]}" $GST/{gpu_p2p_local,libcoyote.so} $H/survey_hacc.sh $G:$W/ || { echo "copy failed"; continue; }
  timeout 120 ssh -n "${O[@]}" $G "bash $W/survey_hacc.sh 2>&1" | grep -v '^[|+]' > "$OUT/survey_$G.txt"
  timeout 60 ssh -n "${O[@]}" $G 'ls -d /opt/rocm*; R=$(ls -d /opt/rocm-6.3* 2>/dev/null | head -1); R=${R:-/opt/rocm}; echo "ROCm used: $R"; $R/bin/rocm-smi --showtopo 2>&1 | head -60; $R/bin/rocm-smi --showbus 2>&1 | head -20
     for d in $(lspci -D | grep -iE "Display|Processing acc|Ethernet|Infiniband" | cut -d" " -f1); do echo "$d numa $(cat /sys/bus/pci/devices/$d/numa_node) root $(readlink -f /sys/bus/pci/devices/$d | cut -d/ -f4) $(lspci -s $d | cut -c9-80)"; done' 2>&1 | grep -v '^[|+]' > "$OUT/topo_$G.txt"
  grep -E "numa|ROCm used" "$OUT/topo_$G.txt" | head -20
  n=$(timeout 30 ssh -n "${O[@]}" $G 'ls /dev/dri/renderD* 2>/dev/null | wc -l' 2>/dev/null | tail -1); n=${n:-4}; echo "render nodes: $n"
  R=$(grep "ROCm used" "$OUT/topo_$G.txt" | awk '{print $3}')
  for a in 0 1 2 3; do for b in 0 1 2 3; do [ $a -lt $b ] || continue
    timeout 100 ssh -n "${O[@]}" $G "cd $W && LD_LIBRARY_PATH=$W:$R/lib timeout 90 ./gpu_p2p_local two $a $b; echo rc \$?" 2>&1 | grep -v '^[|+]' > "$OUT/two_${G}_$a$b.log"
    grep -E "^GPUs|^ok|^FAIL|P2P TWO|rc [1-9]" "$OUT/two_${G}_$a$b.log" | cut -c1-230; done; done
  timeout 30 ssh -n "${O[@]}" $G "rm -rf $W" > /dev/null 2>&1
done
echo "V80 P2P END"
