# Wrong read bits of the U55C image loom-u55c-w38hdr1g (10f64fe0, build dec17_u55c_inc) - 2026-12-17

Symptom (HACC, 2026-12-17): reads answered by a card with this image return a 1 as 0 in line bits 54, 55, 57, 310, 311, 313, about half the time.

WHERE (found): three registers of the PCIe block in the QDMA (host read data, 500 -> 250 MHz), `pcie_4_0_512b_rc_intfc_mod/core_rc_tdata_reg_`
`lower_user_clk_reg[150]`, `upper_user_clk_reg[151]`, `upper_user_clk_reg[153]`. The incremental build moved them from slices to LAGUNA RX_REG sites, straight
across the die boundary from their sending registers (LAGUNA TX_REG): a direct TX_REG -> RX_REG crossing with a clock change.
- 12 B header: data bit b is on lane b + 96 -> 54/55/57 = 150/151/153; a packet starts in the lower or the upper 256 bits -> the other three bits.
- Prediction (a wrong load shows all 1s of {54,311,313} or of {55,57,310}, never a mix): 132 of 132 logged wrong loads (predict.py); the registers gave 0
  in 173 of 173 uses with a 1; loads covering both groups wrong 60 of 60.
- Simulation of the block's own code with the three stuck at 0: same wrong loads, 47 of 490 (both starts) = 23.5 a run, HACC 22 (rc_tb/).
- Whole chip, old (dec11_u55c, works) against new: gates of switch and read buffer identical; these three are the only registers newly on LAGUNA sites; direct
  crossings old 1 (shell axi_rdata[62]), new 4 (the 3 + that one), U280 images 0 and 0, dec17_u55c_opt2 (placed) 0 (pairs.py, laguna.tcl, cmp_chip.py).
WHY a 0 (not known): Vivado's timing calls the crossing fine (setup -0.155, hold +0.163; old placement -0.353, +0.098): the router delayed the sending
registers' clock by 0.75 ns to make hold. Not seen on hardware which: always 0, or a wrong moment (both give 0 for single-line loads). Delay simulation = the same model.
Ruled out: our RTL (T62), loom_rd / its buffer (identical gates, places, delays), the send path (4 KiB stored by the same card, 190 ones in the six bits, 0 wrong).
U280 (20261217_1011_u280): 40 runs x 490,000 random loads, both images, both directions, 0 wrong: could not show it, no such crossing there.

Every read of host memory by a card with this image can be wrong. Do not use it, nor its static checkpoint for shell-only builds.
Files: u280_reads.sh (U280 loads), netlist_tb/ (the switch as built, func: both 128 of 128 right), export_netlist.tcl / dump_*.tcl / rc_timing.tcl / laguna.tcl
(read-only queries), big outputs in /scratch/harshanavkis/loom-proj/netlist_sim.
