#!/usr/bin/env bash
# U55C image with the loom_rx landing limit (Coyote e40e74f3, DESIGN.md 38), the way loom-u55c-w38hdr1g2 (dec17_u55c_opt2) was made:
# 1. from scratch as dec17_u55c_full (static + shell, build_loom.sh switch55 ... -DBUILD_STATIC=1 -DBUILD_SHELL=0) up to shell_opted.dcp; its own
#    place_design (Auto_1) hung on this netlist on 12-17, so that build is stopped there;
# 2. resume_place.sh from its shell_linked.dcp: opt_design ExploreWithRemap (as opt2), place Explore, INCREMENTAL from opt2's routed checkpoint
#    (good placement, 0 direct die crossings), no phys_opt after routing; pnr_shell.tcl runs check_die_crossings.tcl (stops on a crossing into PCIe).
set -euo pipefail
C=/scratch/harshanavkis/loom-proj/Coyote; HW=$C/examples/loom_switch/hw; A=dec18_u55c_rxlim; P=dec18_u55c_rxlim_p
say() { echo "== $(TZ=Europe/Zurich date +%T) $*"; }
cd $C && scripts/fpga/build_loom.sh switch55 $A -DBUILD_STATIC=1 -DBUILD_SHELL=0; say "started $A (from scratch)"
until [ -f $HW/$A/checkpoints/shell_opted.dcp ]; do sleep 60; tmux has-session -t bit_$A 2>/dev/null || { say "$A ENDED before shell_opted.dcp: see $HW/$A/bitgen.log"; exit 1; }; done
sleep 120; say "shell_opted.dcp written: stopping $A (its placement hung on 12-17)"; tmux kill-session -t bit_$A || true; sleep 20
for p in $(pgrep -u "$(id -u)" -f "$HW/$A/" || true); do say "kill $p: $(ps -o args= -p $p | cut -c1-120)"; kill $p || true; done
SRC=$HW/$A INCR=$HW/dec17_u55c_opt2/checkpoints/shell_routed.dcp OPT=ExploreWithRemap bash ~/loom-experiments/lost_beat/resume_place.sh $P Explore
say "started $P: watch with scripts/fpga/wait_build.sh switch55 $P"
cd $C && scripts/fpga/wait_build.sh switch55 $P
