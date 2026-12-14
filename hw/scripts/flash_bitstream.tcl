# Write the PC bitstream into the Arty's Quad-SPI configuration flash at address 0, so the
# board configures itself at power-up (and after a USB replug). Only the sectors the
# bitstream covers are erased: the BIOS image at 12 MB is left alone. Then the bitstream
# is loaded again over JTAG (programming the flash replaces the FPGA design with Vivado's
# flash-programming core). The bitstream is built for x4 SPI at 33 MHz (arty_base.xdc).
#   vivado -mode batch -nojournal -nolog -source hw/scripts/flash_bitstream.tcl -tclargs build/pc/arty_pc.bit [flash part]
if {[llength $argv] < 1} { error "usage: ... -tclargs <arty_pc.bit> \[cfgmem part\]" }
set bit  [file normalize [lindex $argv 0]]
set part [expr {[llength $argv] > 1 ? [lindex $argv 1] : "s25fl128sxxxxxx0-spi-x1_x2_x4"}]
set root [file normalize [file dirname [info script]]/../..]
set out  [file normalize $root/build/pc]
if {![file isfile $bit]} { error "no such bitstream: $bit" }
write_cfgmem -force -format mcs -size 16 -interface SPIx4 \
    -loadbit "up 0x00000000 $bit" -file $out/arty_pc_flash.mcs
if {[file size $bit] > 0x00C00000} { error "bitstream would overlap the BIOS at 12 MB" }

# ---- program it
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets *]
if {[llength $targets] == 0} { error "no JTAG targets found - is the Arty plugged in (micro-USB J10)?" }
# JTAG clock 15 MHz (Vivado's default). It was 6 MHz after the long flash transfer kept failing at 15 MHz
# ("usb bulk read failed") on this board; if that comes back, run with JTAG_HZ=6000000
set_property PARAM.FREQUENCY [expr {[info exists ::env(JTAG_HZ)] ? $::env(JTAG_HZ) : 15000000}] [lindex $targets 0]
open_hw_target [lindex $targets 0]
set dev [lindex [get_hw_devices xc7a100t*] 0]
if {$dev eq ""} { error "no xc7a100t on the JTAG chain (found: [get_hw_devices])" }
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev

set cfgparts [get_cfgmem_parts $part]
if {[llength $cfgparts] == 0} { error "unknown cfgmem part $part" }
create_hw_cfgmem -hw_device $dev [lindex $cfgparts 0]
set mem [get_property PROGRAM.HW_CFGMEM $dev]
set_property PROGRAM.ADDRESS_RANGE  {use_file} $mem
set_property PROGRAM.FILES          [list $out/arty_pc_flash.mcs] $mem
set_property PROGRAM.UNUSED_PIN_TERMINATION {pull-none} $mem
set_property PROGRAM.BLANK_CHECK    0 $mem
set_property PROGRAM.ERASE          1 $mem
set_property PROGRAM.CFG_PROGRAM    1 $mem
set_property PROGRAM.VERIFY         1 $mem
set_property PROGRAM.CHECKSUM       0 $mem
create_hw_bitstream -hw_device $dev [get_property PROGRAM.HW_CFGMEM_BITFILE $dev]
program_hw_devices $dev
refresh_hw_device $dev
program_hw_cfgmem -hw_cfgmem $mem
puts "FLASHED: bitstream at 0x00000000 ($part)"

# ---- back to the PC
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAMMED: $bit -> $dev"
close_hw_target
disconnect_hw_server
close_hw_manager
