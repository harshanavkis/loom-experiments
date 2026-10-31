#!/usr/bin/env bash
# 2026-10-30 (owner: "New pair, keep f6x"): build pair F1-F6 + RDMA_MEM_SHIFT 0 ("f6m"). On loom-switch-f6 a retransmission
# landed whole wrong packets (e5_ptdma/20261030_0710_lreset2 B_5): rdma_mux_retrans addresses the retransmission buffer as
# (vfid|pid|slot<<12) << RDMA_MEM_SHIFT (27) -> slot at bit 39+, the U280 HBM port takes ARADDR[32:0] -> all slots alias.
# Sim (tb/roce2, MEM_BITS=33): shift 27 -> 9,537 wrong landings (m33b), shift 0 -> 0 (m33f, run_m33_20261030.sh).
# NOT committed (owner: commit only when asked): template edited in the working tree; network submodule working tree keeps
# the F1-F6 files (hls_f6_20261029.patch). Both images -DSHELL_PLACE_DIRECTIVE=ExtraTimingOpt (perf_rdma with standard
# placement failed routing twice). Stagers in tmux waitf6m.
set -euo pipefail
C=/scratch/harshanavkis/loom-proj/Coyote
X=/home/harshanavkis/loom-experiments
TPL=$C/hw/templates/common/lynx_pkg_tmplt.txt
md5sum -c --quiet $X/hls_f6_20261029.md5 || { echo "network submodule F6 files changed"; exit 1; }
[ "$(git -C $C/hw/services/network diff | md5sum | cut -d' ' -f1)" = 796dea511d43e499ab37ace5b333dc43 ] || { echo "submodule diff != hls_f6 patch"; exit 1; }
grep -q 'localparam integer RDMA_MEM_SHIFT = 27;' $TPL || { echo "template RDMA_MEM_SHIFT not 27"; exit 1; }
cp $TPL $X/lynx_pkg_tmplt.txt.pre_shift0_20261030
sed -i 's|    localparam integer RDMA_MEM_SHIFT = 27;|    localparam integer RDMA_MEM_SHIFT = 0;   // 2026-10-30: was 27 = retransmission-buffer slot at bit 39+, beyond the U280 HBM port (ARADDR[32:0]): every slot aliased|' $TPL
git -C $C diff -- hw/templates/common/lynx_pkg_tmplt.txt > $X/shift0_20261030.patch
cat $X/shift0_20261030.patch
cd $C
scripts/fpga/build_loom.sh switch build_oct30_f6m -DSHELL_PLACE_DIRECTIVE=ExtraTimingOpt
sleep 60
scripts/fpga/build_loom.sh rdma build_oct30_rdma_f6m -DSHELL_PLACE_DIRECTIVE=ExtraTimingOpt
sleep 5
for b in examples/loom_switch/hw/build_oct30_f6m examples/09_perf_rdma/hw/build_oct30_rdma_f6m; do
    cp $X/hls_f6_20261029.patch $C/$b/hls_f6.patch; cp $X/shift0_20261030.patch $C/$b/shift0.patch
done
tmux new-session -d -s waitf6m "cd $C && { scripts/fpga/wait_build.sh switch build_oct30_f6m loom-switch-f6m > $X/wait_switch_f6m.log 2>&1 & scripts/fpga/wait_build.sh rdma build_oct30_rdma_f6m perf_rdma-f6m > $X/wait_rdma_f6m.log 2>&1; wait; }"
tmux ls | grep -E 'f6m'
