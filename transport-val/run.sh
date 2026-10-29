#!/usr/bin/env bash
# Transport validation for the E8 ns-3 model (2026-10-09), steve: H200 + CX-7, port0 -> port1
# loopback cable (200G), RDMA WRITE, client mlx5_0 -> server mlx5_1. Plain perftest, no apps.
#   T1 latency vs size (ib_write_lat -a), GPU and host memory
#   T2 bandwidth vs size, 1 QP (ib_write_bw -a), GPU memory
#   T3 bandwidth / message rate vs QPs (-q 1..256), 64 B and 7168 B, GPU memory
#   T4 latency (8 B, 4 KiB) while ib_write_bw (16 QPs, 64 KiB) loads the link
#   NVSHMEM shmem_put_bw (GPU-initiated) via sudo
# Usage on steve: sudo bash ~/loom-experiments/transport-val/run.sh [t1 t2 t3 t4 nvshmem]   (outputs next to this script)
# (root: unlimited locked memory for host-memory MRs; perftest GPU latency needs --write_with_imm)
set -uo pipefail
ulimit -l unlimited
U=${SUDO_USER:-$(logname)}; UH=$(getent passwd "$U" | cut -d: -f6)
D=$(dirname "$(readlink -f "$0")"); B=$UH/loom-experiments/perftest-cuda/install/bin; GID=3
WANT=${*:-t1 t2 t3 t4 nvshmem}; want() { [[ " $WANT " == *" $1 "* ]]; }
GPU="--use_cuda=0 --use_cuda_dmabuf"
pair() {  # tool port args... : server on mlx5_1 (core 2), client on mlx5_0 (core 4); retries a failed connect
  local tool=$1 port=$2; shift 2
  for try in 1 2 3; do
    timeout 120 taskset -c 2 $B/$tool -d mlx5_1 -x $GID -p $port "$@" > $D/srv_$port.log 2>&1 &
    sleep 4
    local out; out=$(timeout 120 taskset -c 4 $B/$tool -d mlx5_0 -x $GID -p $port "$@" 127.0.0.1 2>&1)
    wait
    if ! grep -q "Couldn't connect" <<< "$out"; then echo "$out"; return; fi
    port=$((port + 1000))
  done
  echo "$out"
}
want t1 && for rep in 1 2 3; do
  echo "# T1 rep $rep $(date -Is) GPU memory (write with imm)"; pair ib_write_lat $((18515 + 10 * rep)) -a -n 5000 --write_with_imm $GPU
  echo "# T1 rep $rep host memory (write)"; pair ib_write_lat $((18516 + 10 * rep)) -a -n 5000
  echo "# T1 rep $rep host memory (write with imm)"; pair ib_write_lat $((18519 + 10 * rep)) -a -n 5000 --write_with_imm
done > $D/t1_lat.txt
want t2 && { echo "# T2 $(date -Is) GPU memory, 1 QP, tx depth 128"; pair ib_write_bw 18517 -a -t 128 -n 5000 $GPU
  echo "# T2 GPU memory, 4 QPs, tx depth 128"; pair ib_write_bw 18518 -a -q 4 -t 128 -n 5000 $GPU; } > $D/t2_bw.txt
want t3 && : > $D/t3_qps.txt
want t3 && for s in 64 7168; do for q in 1 2 4 8 16 32 64 128 256; do
  echo "# T3 size $s qps $q" >> $D/t3_qps.txt
  pair ib_write_bw $((18600 + q)) -s $s -q $q -t 64 -D 2 $GPU >> $D/t3_qps.txt
done; done
want t4 && { echo "# T4 $(date -Is) idle"; pair ib_write_lat 18520 -s 8 -n 5000 --write_with_imm $GPU; pair ib_write_lat 18521 -s 4096 -n 5000 --write_with_imm $GPU
  timeout 60 $B/ib_write_bw -d mlx5_1 -x $GID -p 18530 -s 65536 -q 16 -D 20 $GPU > $D/srv_load.log 2>&1 &
  sleep 4; timeout 60 $B/ib_write_bw -d mlx5_0 -x $GID -p 18530 -s 65536 -q 16 -D 20 $GPU 127.0.0.1 > $D/t4_load_bw.txt 2>&1 &
  sleep 3
  echo "# T4 loaded"; pair ib_write_lat 18522 -s 8 -n 5000 --write_with_imm $GPU; pair ib_write_lat 18523 -s 4096 -n 5000 --write_with_imm $GPU
  wait; } > $D/t4_lat_load.txt
want nvshmem && bash $UH/loom-experiments/nvshmem-loopback/run_put_bw.sh && cp $UH/loom-experiments/nvshmem-loopback/put_bw_steve.txt $D/nvshmem_put_bw.txt
echo done
