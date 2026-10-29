# Read the U280's die temperature over JTAG (read-only; nothing is programmed)
open_hw_manager
connect_hw_server -allow_non_jtag
foreach t [get_hw_targets] {
    current_hw_target $t
    open_hw_target
    foreach d [get_hw_devices] {
        if {[string match "xcu280*" [get_property PART $d]]} {
            current_hw_device $d
            refresh_hw_device -update_hw_probes false $d
            foreach s [get_hw_sysmons -of_objects $d] {
                refresh_hw_sysmon $s
                puts "TEMP: $d [get_property TEMPERATURE $s] C"
            }
        }
    }
    close_hw_target
}
