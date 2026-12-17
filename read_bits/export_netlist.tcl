# export_netlist.tcl <routed dcp> <out dir>: the answer path as Vivado built it, for simulation (read only: nothing is placed or routed)
set dcp [lindex $argv 0]; set o [lindex $argv 1]
open_checkpoint $dcp
set W inst_shell/inst_dynamic/inst_user_wrapper_0
set f [open $o/hier.txt w]
foreach c [get_cells -quiet $W/*] { puts $f "$c [get_property REF_NAME $c] prim=[get_property IS_PRIMITIVE $c]" }
foreach c [get_cells -quiet $W/inst_user_c0_0/*] { puts $f "$c [get_property REF_NAME $c] prim=[get_property IS_PRIMITIVE $c]" }
foreach c [get_cells -quiet $W/inst_local_credits_host_rd/*] { puts $f "$c [get_property REF_NAME $c] prim=[get_property IS_PRIMITIVE $c]" }
close $f
foreach {n c} [list rd $W/inst_user_c0_0/inst_loom_rd hostrd $W/inst_local_credits_host_rd user $W/inst_user_c0_0 wrap $W] {
    if {[catch {write_verilog -force -mode funcsim -cell $c $o/${n}_func.v} e]} { puts "EXPORT FAILED $n func: $e" } else { puts "EXPORTED $n func" }
}
foreach {n c} [list wrap $W rd $W/inst_user_c0_0/inst_loom_rd] {
    if {[catch {write_verilog -force -mode timesim -sdf_anno false -cell $c $o/${n}_time.v; write_sdf -force -cell $c -process_corner slow $o/${n}_slow.sdf; write_sdf -force -cell $c -process_corner fast $o/${n}_fast.sdf} e]} { puts "EXPORT FAILED $n time: $e" } else { puts "EXPORTED $n time" }
}
# the paths into the read buffer's data inputs of the six bits (DIN pins of line bits 54,55,57,310,311,313) and their neighbours: setup and hold
set B $W/inst_user_c0_0/inst_loom_rd
foreach b {53 54 55 56 57 58 309 310 311 312 313 314} {
    set n [get_nets -quiet -of_objects [get_pins -quiet $B/inst_buf/s_axis_tdata[$b]]]
    foreach t {setup hold} {
        set p [get_timing_paths -quiet -$t -max_paths 1 -through [get_pins -quiet $B/inst_buf/s_axis_tdata[$b]]]
        if {[llength $p]} { puts "BUFDIN $b $t slack [get_property SLACK $p] levels [get_property LOGIC_LEVELS $p] from [get_property STARTPOINT_PIN $p] to [get_property ENDPOINT_PIN $p]" } else { puts "BUFDIN $b $t none ($n)" }
    }
}
report_route_status -file $o/route_status.txt
puts "EXPORT DONE"
