#!/usr/bin/env bash
# 2026-10-29 night (owner: "find a fix for the deadlock caused due to loom like traffic, test it in simulation and then
# start its build too"): build pair rxq8k + HLS retransmission fix F1-F6 (tb/roce2/hls_fix/src, sims run_f6_20261029.sh).
# NOT committed (owner: commit only when asked): the two HLS files are copied into the network submodule's working tree
# (branch offs6 48228db = 6-bit slots) and the exact patch is saved next to each build (hls_f6.patch). Same arguments as
# the rxq8k pair (rdma: standard; switch: -DSHELL_PLACE_DIRECTIVE=ExtraTimingOpt). Stagers in tmux waitf6.
set -euo pipefail
C=/scratch/harshanavkis/loom-proj/Coyote
F=$C/examples/09_perf_rdma/hw/tb/roce2/hls_fix/src/ib_transport_protocol
S=$C/hw/services/network/hls/ib_transport_protocol
X=/home/harshanavkis/loom-experiments
[ "$(git -C $C/hw/services/network rev-parse --short HEAD)" = 48228db ] || { echo "network submodule not at 48228db"; exit 1; }
[ -z "$(git -C $C/hw/services/network status --short --untracked-files=no)" ] || { echo "network submodule already modified"; exit 1; }
cp $F/ib_transport_protocol.cpp $S/ib_transport_protocol.cpp
cp $F/retransmitter/retransmitter.hpp $S/retransmitter/retransmitter.hpp
git -C $C/hw/services/network diff > $X/hls_f6_20261029.patch
md5sum $S/ib_transport_protocol.cpp $S/retransmitter/retransmitter.hpp $X/hls_f6_20261029.patch | tee $X/hls_f6_20261029.md5
cd $C
scripts/fpga/build_loom.sh rdma build_oct29_rdma_f6
sleep 60
scripts/fpga/build_loom.sh switch build_oct29_f6 -DSHELL_PLACE_DIRECTIVE=ExtraTimingOpt
sleep 5
for b in examples/09_perf_rdma/hw/build_oct29_rdma_f6 examples/loom_switch/hw/build_oct29_f6; do
    [ -d $C/$b ] && cp $X/hls_f6_20261029.patch $C/$b/hls_f6.patch
done
tmux new-session -d -s waitf6 "cd $C && { scripts/fpga/wait_build.sh rdma build_oct29_rdma_f6 perf_rdma-f6 > $X/wait_rdma_f6.log 2>&1 & scripts/fpga/wait_build.sh switch build_oct29_f6 loom-switch-f6 > $X/wait_switch_f6.log 2>&1; wait; }"
tmux ls | grep -E 'f6'
