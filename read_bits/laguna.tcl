# laguna.tcl <dcp> <out file>: registers on die-crossing sites with their clock (read only)
open_checkpoint [lindex $argv 0]
set f [open [lindex $argv 1] w]
foreach c [get_cells -hier -filter {IS_PRIMITIVE && LOC =~ LAGUNA*}] { puts $f "$c [get_property LOC $c] [get_property BEL $c] [join [get_clocks -quiet -of_objects [get_pins -quiet $c/C]] ,]" }
close $f
puts "LAGUNA DONE"
