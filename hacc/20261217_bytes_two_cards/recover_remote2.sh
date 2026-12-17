export TERM=xterm; source /tools/Xilinx/Vivado/2024.2/settings64.sh; cd /tmp; rm -rf /tmp/hunnibhavi_loom
id() { echo "$(cat /sys/bus/pci/devices/0000:$1:00.0/vendor 2>/dev/null)$(cat /sys/bus/pci/devices/0000:$1:00.0/device 2>/dev/null)"; }
echo "found a1 $(id a1) 81 $(id 81); $(uptime -p)"
if [ "$(id a1)$(id 81)" = 0x10ee0x505c0x10ee0x505c ]; then echo "BOTH DEFAULT ALREADY"; exit 0; fi
setsid nohup hw_server -s tcp::3121 > /dev/null 2>&1 < /dev/null & sleep 4
cat > /tmp/hunnibhavi_r.tcl <<'T'
open_hw_manager
foreach i {1 2 3 4} { if {![catch {connect_hw_server -url localhost:3121 -allow_non_jtag}]} break; after 5000 }
foreach s {XFL13BA4HVZYA} {
    if {[catch { set t [get_hw_targets */xilinx_tcf/Xilinx/$s]; current_hw_target $t; set_property PARAM.FREQUENCY 15000000 $t; open_hw_target
        set d [lindex [get_hw_devices xcu280_u55c_0] 0]; current_hw_device $d; refresh_hw_device -update_hw_probes false $d; boot_hw_device $d; close_hw_target } e]} { puts "Q $s BOOT FAILED: [string map {\n " "} $e] $::errorInfo" } else { puts "Q $s BOOT OK" }
}
T
timeout 150 vivado -mode batch -nolog -nojournal -source /tmp/hunnibhavi_r.tcl 2>&1 | grep -E "^Q" | cut -c1-200; pkill -u $(/usr/bin/id -u) -x hw_server; rm -rf /tmp/hunnibhavi* ~/.Xil ~/.Xilinx
