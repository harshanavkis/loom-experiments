#!/usr/bin/env bash
# dec17_u55c_full hung in place_design (Phase 3.4 "Place Remaining", directive Auto_1; 8 s in dec11_u55c). Go on from its shell_opted.dcp in a directory of its own
# with another placer directive and without the phys_opt pass after routing (0.016 ns in 3 h on dec11_u55c, 0 in 1 h 47 on dec16_hdrfix).
# 05:51 UTC: p1 (Explore) and p2 (ExtraTimingOpt) hung in the same phase: the placer tries every site for a cell that fits nowhere. So also: INCR=<routed checkpoint> =
# implement incrementally from it (dec11_u55c, the U55C image that works; only read_request_trimmer + ack_gap_enforcer differ), OPT=<directive> = from shell_linked.dcp
# with another opt_design, i.e. another netlist.
#   SRC=<build dir with shell_linked/opted.dcp, default dec17_u55c_full> (2026-12-18); SLLOFF=1: USER_SLL_REG FALSE on the PCIe block's registers
#   [INCR=dcp] [OPT=directive] resume_place.sh <new build name> <place_design directive>     -> tmux session bit_<name>, log <dir>/bitgen.log (as build_bitstream.sh, so wait_build.sh works)
set -euo pipefail
C=/scratch/harshanavkis/loom-proj/Coyote; HW=$C/examples/loom_switch/hw; S=${SRC:-$HW/dec17_u55c_full}; N=$1; DIR=$2; B=$HW/$N
[ -e $B ] && { echo "$B exists"; exit 1; }
mkdir -p $B/{checkpoints,reports,logs,bitstreams}; if [ -n "${OPT:-}" ]; then cp $S/checkpoints/shell_linked.dcp $B/checkpoints/; else cp $S/checkpoints/shell_opted.dcp $B/checkpoints/; fi
for f in base.tcl pnr_shell.tcl bitgen.tcl; do sed "s|$S|$B|g" $S/$f > $B/$f; done
python3 - $B $DIR "${INCR:-}" "${OPT:-}" <<'PY'
import sys, os
b,d,incr,opt=sys.argv[1:]
p=b+'/base.tcl'; s=open(p).read()
for a,n in [('set cfg(build_opt_postroute)    1','set cfg(build_opt_postroute)    0'),('set cfg(shell_place_dir)       Auto_1','set cfg(shell_place_dir)       '+d)]:
    assert s.count(a)==1,a; s=s.replace(a,n)
import re
if incr: s,k=re.subn(r'set cfg\(shell_incr_dcp\).*','set cfg(shell_incr_dcp)         '+incr,s); assert k==1,'shell_incr_dcp'
open(p,'w').write(s)
p=b+'/pnr_shell.tcl'; s=open(p).read()
i=s.index('open_checkpoint "$dcp_dir/shell_linked.dcp"'); m='write_checkpoint -force "$dcp_dir/shell_opted.dcp"'; j=s.index(m)+len(m)
s=s[:i]+('open_checkpoint "$dcp_dir/shell_linked.dcp"\nopt_design -directive '+opt+'\n'+m if opt else 'open_checkpoint "$dcp_dir/shell_opted.dcp"')+s[j:]
# the check for direct die crossings (Coyote scripts/impl/check_die_crossings.tcl): $S was generated before it existed (2026-12-17), so it is taken from the template
if 'check_die_crossings' not in s:
    t=open(b+'/../../../../scripts/impl/pnr_shell.tcl.in').read(); blocks=re.findall(r'if \{\$cfg\(fdev\) eq "u55c"\} \{\n.*?\n\}\n',t,re.S); assert len(blocks)==2
    for a,n in [('source "'+b+'/base.tcl"\n','source "$scripts_dir/impl/check_die_crossings.tcl"\n'),('puts "[color $clr_flow "** Shell phys_opt_design completed"]"\n',blocks[0]),('puts "[color $clr_flow "** Shell post route phys_opt_design completed"]"\n',blocks[1])]:
        assert s.count(a)==1,a; s=s.replace(a,a+n)
if os.environ.get('SLLOFF') == '1':   # owner rule 2026-12-17: only after check_die_crossings fired (2026-12-18 dec18_u55c_rxlim_p)
    a='puts "[color $clr_flow "**"]"\n\nif {$cfg(build_opt) eq 1} {\n    # Auto_1 is not available'
    assert s.count(a)==1, 'SLLOFF anchor'
    ins=('# LOOM (2026-12-18): no register of the PCIe block in a LAGUNA site (check_die_crossings fired with this netlist)\n'
         'set sll_off [get_cells -quiet -hierarchical -regexp -filter {IS_SEQUENTIAL && NAME =~ "inst_static/.*/(qdma|xdma)_0/.*"}]\n'
         'if {[llength $sll_off] == 0} { error "USER_SLL_REG: no register of the PCIe block found" }\n'
         'set_property USER_SLL_REG FALSE $sll_off\n'
         'puts "[color $clr_flow "** USER_SLL_REG FALSE on [llength $sll_off] registers of the PCIe block"]"\n')
    s=s.replace(a, 'puts "[color $clr_flow "**"]"\n'+ins+'\nif {$cfg(build_opt) eq 1} {\n    # Auto_1 is not available')
open(p,'w').write(s)
PY
grep -c 'check_die_crossings "' $B/pnr_shell.tcl | grep -qx 2 || { echo "the die-crossing check is missing in $B/pnr_shell.tcl"; exit 1; }
grep -l "$S/" $B/*.tcl && { echo "old paths left"; exit 1; }     # "$S/": a new name may begin with the old one (2026-12-18)
{ cat $S/BUILD_INFO.txt; echo "resumed:    $(date -Is) from $(basename $S)/checkpoints, opt_design ${OPT:-as there (Explore)}, incremental from ${INCR:-none}, place_design -directive $DIR, no phys_opt after routing"; } > $B/BUILD_INFO.txt
source $C/scripts/fpga/vivado_env.sh; V=/share/xilinx/Vivado/2023.2/bin/vivado
echo "$(vivado_env "$(vivado_version_for u55c)") cd $B && $V -mode tcl -source $B/pnr_shell.tcl -notrace && $V -mode tcl -source $B/bitgen.tcl -notrace" > $B/.resume_cmd.sh
tmux new-session -d -s bit_$N "xilinx-shell -c 'bash $B/.resume_cmd.sh' 2>&1 | tee $B/bitgen.log"
echo "started bit_$N ($DIR)"
