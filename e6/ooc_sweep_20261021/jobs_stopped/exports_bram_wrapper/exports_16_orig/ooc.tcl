set_param general.maxThreads 4
read_verilog -sv /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw/build_oct14_qdma64/example_loom_switch_shell/hdl/lynx_pkg.sv
read_verilog -sv /home/harshanavkis/loom-experiments/e6/ooc_sweep_20261021/orig/loom_exports.sv
read_verilog -sv /home/harshanavkis/loom-experiments/e6/ooc_sweep_20261021/src/ooc_exports_top.sv
synth_design -mode out_of_context -top ooc_exports_top -part xcu280-fsvh2892-2L-e -generic N_EXP=16 -generic IDX_BITS=8 -verilog_define ORIG_RTL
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
