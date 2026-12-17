open_checkpoint /scratch/harshanavkis/loom-proj/Coyote/examples/loom_switch/hw/dec17_u55c_inc/checkpoints/shell_routed.dcp
set f [open /tmp/claude-1005/-home-harshanavkis/c2302878-93da-41f4-bd18-b93dcb09a53c/scratchpad/tim/dec17_u55c_inc/paths.txt w]
foreach p [get_timing_paths -quiet -max_paths 60000 -nworst 1 -slack_lesser_than -0.30 -setup] {
    puts $f "[get_property SLACK $p] [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p] [get_property LOGIC_LEVELS $p]"
}
close $f
puts "Q done"
