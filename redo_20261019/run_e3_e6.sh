#!/usr/bin/env bash
# 2026-10-19 (clara only, no testbed): E3 = tb_loom_switch_top T24 zero-load cycles on HEAD RTL (= loom-switch-qdma64's,
# no switch RTL commit after a01db078; loom_ingress W buffer 17d01180 is in); E6 = hierarchical utilization of today's
# routed images: U280 build_oct14_qdma64 (Loom), V80 build_oct15_rawin, U280 build_oct15_rdma_qdma (RDMA baseline).
C=/scratch/harshanavkis/loom-proj/Coyote; E6=/home/harshanavkis/loom-experiments/e6; E3=/home/harshanavkis/loom-experiments/e3
D=$(date -u +%Y%m%d); mkdir -p $E3/$D $E6/$D
echo "=== E3 $(date -u +%T)"
TBS=tb_loom_switch_top bash $C/examples/loom_switch/hw/tb/run_tbs.sh > $E3/$D/tb_loom_switch_top.log 2>&1; echo "E3 tb exit $?"
cp $C/examples/loom_switch/hw/tb/work/xsim_tb_loom_switch_top.log $E3/$D/ 2>/dev/null
grep -E "^lat|PASS|FAIL" $E3/$D/xsim_tb_loom_switch_top.log | tail -40
echo "=== E6 $(date -u +%T)"
source $C/scripts/fpga/vivado_env.sh
xilinx-shell -c "$(vivado_env 2023.2) cd $E6/$D && vivado -mode batch -nolog -nojournal -notrace -source $E6/util.tcl -tclargs $C/examples/loom_switch/hw/build_oct14_qdma64/checkpoints/shell_routed.dcp $E6/$D/u280_switch_qdma64" > $E6/$D/u280.log 2>&1; echo "U280 exit $?"
xilinx-shell -c "$(vivado_env 2025.1) cd $E6/$D && vivado -mode batch -nolog -nojournal -notrace -source $E6/util.tcl -tclargs $C/examples/loom_ce/hw/build_oct15_rawin/checkpoints/shell_routed.dcp $E6/$D/v80_ce_rawin" > $E6/$D/v80.log 2>&1; echo "V80 exit $?"
xilinx-shell -c "$(vivado_env 2023.2) cd $E6/$D && vivado -mode batch -nolog -nojournal -notrace -source $E6/util.tcl -tclargs $C/examples/09_perf_rdma/hw/build_oct15_rdma_qdma/checkpoints/shell_routed.dcp $E6/$D/u280_rdma_qdma" > $E6/$D/rdma.log 2>&1; echo "RDMA exit $?"
ls -la $E6/$D/*.rpt
echo "E3E6: done $(date -Is)"
