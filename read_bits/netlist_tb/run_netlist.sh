#!/usr/bin/env bash
# run_netlist.sh <build: dec11_u55c | dec17_u55c_inc> <func | slow | fast> "<period ps>..." [ROUNDS]: tb_wrap_reads on the built circuit
#   func = no delays; slow / fast = the wires' and gates' real delays (SDF, that corner; late data is taken as it is: no X)
cd "$(dirname "$0")"; command -v xvlog > /dev/null || exec xilinx-shell "$(pwd)/$(basename "$0")" "$@"
H=$PWD; N=/scratch/harshanavkis/loom-proj/netlist_sim/$1; K=$([ $2 = func ] && echo func || echo time); D=$N/sim_$2; mkdir -p $D; cd $D
C=/scratch/harshanavkis/loom-proj/Coyote; PKG=$C/examples/loom_switch/hw/dec11_u55c/example_loom_switch_shell/hdl/lynx_pkg.sv
python3 $H/gen_shim.py $N/wrap_$K.v shim.sv > shim.log || exit 1
[ snap.ok -nt $H/tb_wrap_reads.sv ] || {
xvlog $N/wrap_$K.v > xvlog1.log 2>&1 && xvlog -sv -i $C/hw/hdl/pkg $PKG $H/tb_wrap_reads.sv shim.sv > xvlog2.log 2>&1 || { grep -h ERROR xvlog*.log | head; echo "COMPILE FAILED"; exit 1; }
if [ $K = func ]; then xelab -debug off -L unisims_ver -L unimacro_ver -L secureip tb_wrap_reads glbl -s sim > xelab.log 2>&1
else xelab -debug off -maxdelay -sdfmax /tb_wrap_reads/dut_s/dut=$N/wrap_$2.sdf -transport_int_delays -pulse_r 0 -pulse_int_r 0 -pulse_e 0 -pulse_int_e 0 -notimingchecks -L simprims_ver -L secureip tb_wrap_reads glbl -s sim > xelab.log 2>&1; fi
[ $? = 0 ] || { grep -h ERROR xelab.log | head; echo "ELAB FAILED"; exit 1; }; touch snap.ok; }
for p in $3; do echo "== $1 $2 P=$p"; xsim -R sim -testplusarg P=$p -testplusarg ROUNDS=${4:-4} > sim_$p.log 2>&1; grep -E '^(LOST|WRONG|SIM|  line bit)' sim_$p.log; done; echo "NETLIST DONE $1 $2"
