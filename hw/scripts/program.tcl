# Program a bitstream into the Arty's FPGA over JTAG (volatile; lost on power-off).
#   vivado -mode batch -source hw/scripts/program.tcl -tclargs build/smoke/arty_smoke.bit
if {[llength $argv] != 1} { error "usage: vivado -mode batch -source program.tcl -tclargs <file.bit>" }
set bit [file normalize [lindex $argv 0]]
if {![file isfile $bit]} { error "no such bitstream: $bit" }

open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets *]
if {[llength $targets] == 0} { error "no JTAG targets found - is the Arty plugged in (micro-USB J10)?" }
open_hw_target [lindex $targets 0]

set dev [lindex [get_hw_devices xc7a100t*] 0]
if {$dev eq ""} { error "no xc7a100t on the JTAG chain (found: [get_hw_devices])" }
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAMMED: $bit -> $dev"
close_hw_target
disconnect_hw_server
close_hw_manager
