# the wrapper's extra (replicated-net) pins: which net outside the block ties them together (read only)
open_checkpoint [lindex $argv 0]
set f [open [lindex $argv 1]/alias.txt w]
set c [get_cells inst_shell/inst_dynamic/inst_user_wrapper_0]
foreach p [get_pins -quiet -of_objects $c -filter "NAME =~ *alias*"] {
    set n [get_nets -quiet -boundary_type upper -of_objects $p]
    puts $f "[get_property REF_PIN_NAME $p]\t[get_property DIRECTION $p]\t$n\tdriver [get_pins -quiet -leaf -of_objects $n -filter {DIRECTION == OUT}]"
}
close $f
puts "ALIAS DONE"
