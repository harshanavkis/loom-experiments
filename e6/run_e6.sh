#!/usr/bin/env bash
# E6: per-component resources from the routed images (U280 switch, V80 copy engine)
C=/scratch/harshanavkis/loom-proj/Coyote; E=/home/harshanavkis/loom-experiments/e6
source $C/scripts/fpga/vivado_env.sh
xilinx-shell -c "$(vivado_env 2023.2) cd $E && vivado -mode batch -nolog -nojournal -notrace -source $E/util.tcl -tclargs $C/examples/loom_switch/hw/build_oct06_coalesce_clean/checkpoints/shell_routed.dcp $E/u280_switch" > $E/u280.log 2>&1; echo "U280 exit $?"
xilinx-shell -c "$(vivado_env 2025.1) cd $E && vivado -mode batch -nolog -nojournal -notrace -source $E/util.tcl -tclargs $C/examples/loom_ce/hw/build_oct07_prog2/checkpoints/shell_routed.dcp $E/v80_ce" > $E/v80.log 2>&1; echo "V80 exit $?"
ls -la $E/*.rpt
