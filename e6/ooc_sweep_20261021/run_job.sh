#!/usr/bin/env bash
# One OOC point: run_job.sh <table|exports> <entries> <new|orig>
# synth -> opt -> place -> phys_opt -> route on the U280 part at 250 MHz; reports in jobs/<name>/.
set -uo pipefail
D=$(cd "$(dirname "$0")" && pwd)
KIND=$1; N=$2; RTL=$3
C=/scratch/harshanavkis/loom-proj/Coyote
PKG=$C/examples/loom_switch/hw/build_oct14_qdma64/example_loom_switch_shell/hdl/lynx_pkg.sv
if [ "$RTL" = orig ]; then HDL=$D/orig; DEF="-verilog_define ORIG_RTL"; else HDL=$C/examples/loom_switch/hw/src/hdl; DEF=""; fi
if [ "$KIND" = table ]; then MOD=loom_table; TOP=ooc_table_top; GEN="-generic N_WIN=$N"
else MOD=loom_exports; TOP=ooc_exports_top; IB=8; [ "$N" -gt 256 ] && IB=$(python3 -c "import math;print(math.ceil(math.log2($N)))")
     GEN="-generic N_EXP=$N -generic IDX_BITS=$IB"; fi
NAME=${KIND}_${N}_${RTL}; OUT=$D/jobs/$NAME; mkdir -p "$OUT"; cd "$OUT"
cat > ooc.tcl <<TCL
set_param general.maxThreads 4
read_verilog -sv $PKG
read_verilog -sv $HDL/$MOD.sv
read_verilog -sv $D/src/$TOP.sv
synth_design -mode out_of_context -top $TOP -part xcu280-fsvh2892-2L-e $GEN $DEF
create_clock -period 4.000 -name aclk [get_ports aclk]
report_utilization -hierarchical -hierarchical_depth 1 -file util_synth.rpt
report_timing_summary -max_paths 3 -file timing_synth.rpt
opt_design
place_design
phys_opt_design
route_design
report_utilization -hierarchical -hierarchical_depth 1 -file util_route.rpt
report_utilization -file util_route_full.rpt
report_timing_summary -max_paths 5 -file timing_route.rpt
report_timing -max_paths 3 -nworst 1 -file worst_route.rpt
TCL
echo "$(date -u +%FT%TZ) START $NAME commit=$(git -C $C rev-parse --short HEAD) rtl=$RTL"
if xilinx-shell -c "cd $OUT && vivado -mode batch -nolog -nojournal -notrace -source ooc.tcl" > vivado.log 2>&1 && [ -f timing_route.rpt ]; then
    WNS=$(grep -m1 -A2 'WNS(ns)' timing_route.rpt | tail -1 | awk '{print $1}')
    echo "$(date -u +%FT%TZ) DONE $NAME WNS=$WNS"
else
    echo "$(date -u +%FT%TZ) FAILED $NAME"; grep -E '^ERROR' vivado.log | head -3
fi
