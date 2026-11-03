#!/usr/bin/env bash
# 2026-11-03: Table 4 (tables/eval-resources.tex) regenerated from the evaluated image loom-switch-f6m
# (build_oct30_f6m, bitstream md5 33bafffc = ~/coyote-bitstreams/loom-switch-f6m). Was build_oct14_qdma64 (10-19).
C=/scratch/harshanavkis/loom-proj/Coyote; E6=/home/harshanavkis/loom-experiments/e6; D=20261103
source $C/scripts/fpga/vivado_env.sh
echo "=== E6 f6m $(date -u +%T)"
xilinx-shell -c "$(vivado_env 2023.2) cd $E6/$D && vivado -mode batch -nolog -nojournal -notrace -source $E6/util.tcl -tclargs $C/examples/loom_switch/hw/build_oct30_f6m/checkpoints/shell_routed.dcp $E6/$D/u280_switch_f6m" > $E6/$D/u280.log 2>&1; echo "U280 exit $?"
ls -la $E6/$D/*.rpt
python3 $E6/20261019/split_shell.py $E6/$D/u280_switch_f6m_hier.rpt > $E6/$D/split.txt 2>&1; cat $E6/$D/split.txt
echo "E6F6M: done $(date -Is)"
