# E6: hierarchical utilization of a routed checkpoint: argv = dcp out_prefix
set dcp [lindex $argv 0]; set out [lindex $argv 1]
open_checkpoint $dcp
report_utilization -hierarchical -hierarchical_depth 14 -file ${out}_hier.rpt
report_utilization -file ${out}_total.rpt
