#!/usr/bin/env bash
cd "$(dirname "$0")"; command -v xvlog > /dev/null || exec xilinx-shell "$(pwd)/$(basename "$0")"
S=/scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw/dec11_u55c/example_loom_switch_static/example_loom_switch.gen/sources_1/bd/design_static/ip/design_static_qdma_0_0/ip_0/source
H=$PWD; D=/scratch/harshanavkis/loom-proj/netlist_sim/rc_tb; mkdir -p $D; cd $D
xvlog -sv $H/tb_rc.sv > x1.log 2>&1; xvlog $S/design_static_qdma_0_0_pcie4c_ip_512b_{rc_intfc,sync_fifo,rc_output_mux}.v >> x1.log 2>&1; grep ERROR x1.log | head
for f in 0 1; do xelab -generic_top FAULT=$f -L unisims_ver tb_rc -s rc$f > e$f.log 2>&1 || grep ERROR e$f.log | head; xsim -R rc$f 2>&1 | grep -E "^RC|line bit|NO PACKET|starts in|ERROR"; done; echo "RC SIM DONE"
