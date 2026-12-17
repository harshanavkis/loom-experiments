# rc_timing.tcl <routed dcp> <out dir>: the PCIe read-data (RC) registers: positions, timing in, out (read only)
set o [lindex $argv 1]
open_checkpoint [lindex $argv 0]
set R inst_static/inst_int_static/qdma_0/inst/pcie4c_ip_i/inst/design_static_qdma_0_0_pcie4c_ip_pcie_4_0_pipe_inst/pcie4_0_512b_intfc_mod/pcie_4_0_512b_intfc_int_mod/pcie_4_0_512b_rc_intfc_mod
set f [open $o/rc.txt w]
foreach c [get_cells -quiet "$R/core_rc_tdata_reg_*"] {
    set d [get_pins -quiet $c/D]
    puts -nonewline $f "[lindex [split $c /] end]\t[get_property REF_NAME $c]\t[get_property LOC $c]\t[get_property BEL $c]"
    foreach t {setup hold} { foreach {w a} [list in [list -to $d] out [list -from [get_pins $c/C]]] {
        set p [get_timing_paths -quiet -$t -max_paths 1 {*}$a]
        if {[llength $p]} { puts -nonewline $f "\t$w.$t=[get_property SLACK $p]:skew[get_property SKEW $p]:[get_property STARTPOINT_CLOCK $p]>[get_property ENDPOINT_CLOCK $p]:req[get_property REQUIREMENT $p]:exc[get_property EXCEPTION $p]:[get_property CORNER $p]" } else { puts -nonewline $f "\t$w.$t=none" }
    } }
    puts $f ""
}
close $f
foreach n {lower_user_clk_reg[150] upper_user_clk_reg[151] upper_user_clk_reg[153] lower_user_clk_reg[151] lower_user_clk_reg[149]} {
    set c [get_cells -quiet $R/core_rc_tdata_reg_$n]
    puts "#### $n"
    foreach t {setup hold} { report_timing -$t -to [get_pins $c/D] -max_paths 1 -path_type full_clock_expanded -file $o/rc_tmp.rpt; set h [open $o/rc_tmp.rpt]; puts [read $h]; close $h }
}
report_timing_summary -no_detailed_paths -file $o/summary.rpt
check_timing -file $o/check_timing.rpt
report_exceptions -file $o/exceptions.rpt
puts "RC DONE"
