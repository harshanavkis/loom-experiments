# dump_chip.tcl <routed dcp> <out dir>: the whole chip's gates, cell positions and wire routes (read only)
set o [lindex $argv 1]
open_checkpoint [lindex $argv 0]
write_verilog -force -mode funcsim $o/chip_func.v; puts "CHIP gates"
set cells [get_cells -hier -filter IS_PRIMITIVE]
set f [open $o/chip_place.txt w]
foreach c $cells l [get_property LOC $cells] b [get_property BEL $cells] { puts $f "$c $l $b" }
close $f; puts "CHIP cells [llength $cells]"
set nets [get_nets -hier -top_net_of_hierarchical_group -filter {TYPE == SIGNAL || TYPE == LOCAL_CLOCK}]
puts "CHIP nets [llength $nets]"
set f [open $o/chip_route.txt w]
set N [llength $nets]
for {set i 0} {$i < $N} {incr i 20000} {
    set s [lrange $nets $i [expr {$i + 19999}]]
    foreach n $s r [get_property ROUTE $s] t [get_property ROUTE_STATUS $s] { puts $f "$n\t$t\t$r" }
}
close $f
puts "CHIP DONE"
