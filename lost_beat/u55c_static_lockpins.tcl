open_checkpoint /home/harshanavkis/coyote-bitstreams/loom-u55c-w38arb1g/static/static_routed_locked_u55c.dcp
set p {inst_static/inst_cnvrt_static/inst_s0_axi_main/genblk1[1].inst_reg}
foreach c [get_cells -quiet [list "$p/nolabel_line39_i_2" "$p/nolabel_line39_i_5"]] {
    puts "Q $c ref [get_property REF_NAME $c] loc [get_property LOC $c] bel [get_property BEL $c] fixed [get_property IS_BEL_FIXED $c] LOCK_PINS [get_property LOCK_PINS $c]"
    foreach pin [get_pins -of $c] { puts "Q   [get_property REF_PIN_NAME $pin] net [get_nets -of $pin] belpin [get_bel_pins -quiet -of $pin]" }
}
set n 0; set bad 0
foreach c [get_cells -quiet -hier -filter {REF_NAME =~ LUT* && LOCK_PINS != ""}] { incr n }
puts "Q LUTs with locked pins in the static: $n"
