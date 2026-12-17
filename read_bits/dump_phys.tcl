# dump_phys.tcl <routed dcp> <out dir>: placement and routing of the answer path (read only)
set o [lindex $argv 1]
open_checkpoint [lindex $argv 0]
set W inst_shell/inst_dynamic/inst_user_wrapper_0
set cells [get_cells -quiet -hier -filter "IS_PRIMITIVE && (NAME =~ $W/inst_user_c0_0/inst_loom_rd/* || NAME =~ $W/inst_local_credits_host_rd/* || NAME =~ $W/inst_remote_credits_wr_rdma/*)"]
puts "PHYS cells [llength $cells]"
set f [open $o/place.txt w]
foreach c $cells { puts $f "$c [get_property REF_NAME $c] [get_property LOC $c] [get_property BEL $c]" }
close $f
set nets [get_nets -quiet -segments -of_objects [get_pins -quiet -of_objects $cells]]
set seen [dict create]
set f [open $o/route.txt w]
foreach n [get_nets -quiet -top_net_of_hierarchical_group -segments $nets] {
    if {[dict exists $seen $n]} continue
    dict set seen $n 1
    if {[get_property TYPE $n] in {POWER GROUND GLOBAL_CLOCK}} continue
    puts $f "$n\t[get_property ROUTE_STATUS $n]\t[get_property ROUTE $n]"
}
close $f
puts "PHYS nets [dict size $seen]"
set f [open $o/slack.txt w]
set B $W/inst_user_c0_0/inst_loom_rd/inst_buf
foreach pin [get_pins -quiet -of_objects [get_cells -quiet -hier -filter "NAME =~ $B/*mem_reg_*"] -filter "REF_PIN_NAME =~ DIN* || REF_PIN_NAME =~ DOUT* || REF_PIN_NAME =~ EN* || REF_PIN_NAME =~ WE* || REF_PIN_NAME =~ ADDR*"] {
    set dir [get_property DIRECTION $pin]
    foreach t {setup hold} {
        set p [expr {$dir eq "IN" ? [get_timing_paths -quiet -$t -max_paths 1 -to $pin] : [get_timing_paths -quiet -$t -max_paths 1 -through $pin]}]
        if {[llength $p]} { puts $f "$pin $t [get_property SLACK $p] [get_property CORNER $p] [get_property SKEW $p] [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p] net=[get_nets -quiet -of_objects $pin]" }
    }
}
close $f
set f [open $o/clock.txt w]
foreach c [get_clocks -quiet -of_objects [get_pins $W/aclk]] { puts $f "$c period [get_property PERIOD $c]" }
foreach n [get_nets -quiet -of_objects [get_pins -quiet $W/aclk]] { puts $f "$n root [get_property -quiet CLOCK_ROOT $n]" }
close $f
puts "PHYS DONE"
