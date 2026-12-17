# The U55C build's check for direct die crossings, tried on finished builds (2026-12-17)
Coyote `scripts/impl/check_die_crossings.tcl`, called twice by the generated `pnr_shell.tcl` (after placement, after routing). No build was run: the real
generated `pnr_shell.tcl` ran with Vivado's own steps replaced by nothing and finished checkpoints as its design (`run.tcl`).

| Run | Placed design | Routed design | Result |
|---|---|---|---|
| opt2 | dec17_u55c_opt2 | dec17_u55c_opt2 | 0 crossings twice, goes to the end, exit 0, shell_routed.dcp written |
| inc_placed | dec17_u55c_inc | - | stops before routing: 3 in the PCIe block (bits 150, 151, 153, the known ones), 1 elsewhere listed, exit 1 |
| inc_routed | dec17_u55c_opt2 | dec17_u55c_inc | stops after routing with the same 3, exit 1; saved as shell_routed_die_crossings.dcp, no shell_routed.dcp |

Not shown: that `make bitgen` as a whole ends there (make stops at a step that exits 1). `lost_beat/resume_place.sh` takes the check from the template (dry run, no build).
