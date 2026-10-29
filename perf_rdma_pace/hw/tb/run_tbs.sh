#!/usr/bin/env bash
# Block testbenches for the host-read depth (N_HOST_RD_OUTSTANDING) and the
# landing pacer, in XSIM. PKG=32 (default) or PKG=8 picks the rendered
# lynx_pkg (../build_sim32 or ../build_sim8). TBS selects testbenches.
set -u
cd "$(dirname "$0")"

if ! command -v xvlog >/dev/null 2>&1; then
    exec xilinx-shell "$(pwd)/$(basename "$0")" "$@"
fi

PKG=${PKG:-32}
C=/scratch/harshanavkis/loom-proj/Coyote/hw/hdl
LYNX_PKG=../build_sim$PKG/sim/lynx_pkg.sv
[ -f "$LYNX_PKG" ] || { echo "no $LYNX_PKG (see README in this dir)"; exit 1; }
TBS="${TBS:-tb_pacer tb_mmu_arb tb_tlb_fsm_rd tb_host_rd}"

SRCS="$LYNX_PKG $C/pkg/axi_intf.sv $C/pkg/lynx_intf.sv \
      $C/common/queues/fifo.sv $C/common/queues/queue_stream.sv $C/common/queues/queue_meta.sv \
      $C/common/regs/meta_reg.sv $C/common/regs/axisr_reg.sv $C/common/ram/sp_ram_c.sv \
      $C/user/dest/dest_req_mux.sv $C/user/dest/dest_req_arb.sv $C/user/req/req_parser.sv \
      $C/user/axis_mux/axis_mux_user_rd.sv $C/user/credits/req_credits_rd.sv \
      $C/user/credits/local_credits_host_rd.sv $C/mmu/mmu_arbiter.sv $C/mmu/tlb_fsm.sv \
      ../src/hdl/perf_rdma_pacer.sv \
      sim_axisr_data_fifo_512.sv sim_axis_register_slice_meta.sv \
      /scratch/harshanavkis/loom-proj/Coyote/examples/loom/hw/tb/sim_axisr_register_slice_512.sv \
      $(for t in $TBS; do echo $t.sv; done)"

W=work$PKG
mkdir -p $W && cd $W
GLBL=/share/xilinx/Vivado/2023.2/data/verilog/src/glbl.v
xvlog $GLBL > xvlog_glbl.log 2>&1 || { tail -5 xvlog_glbl.log; echo "COMPILE FAILED (glbl)"; exit 1; }
xvlog -sv -i $C/pkg $(for s in $SRCS; do case $s in /*) echo $s;; *) echo ../$s;; esac; done) > xvlog.log 2>&1 \
    || { grep -E "ERROR" xvlog.log | head -20; echo "COMPILE FAILED"; exit 1; }

rc=0
for t in $TBS; do
    xelab -L xpm -debug off -relax $t glbl -s ${t}_sim > xelab_$t.log 2>&1 \
        || { grep -E "ERROR" xelab_$t.log | head -10; echo "$t: ELAB FAILED"; rc=1; continue; }
    xsim ${t}_sim -R > xsim_$t.log 2>&1
    grep -E "^  (ok|FAIL)|PASSED|FAILED|TIMEOUT|Error|Fatal" xsim_$t.log
    grep -q "PASSED" xsim_$t.log || rc=1
done
exit $rc
