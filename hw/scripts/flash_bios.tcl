# Write the BIOS image (system BIOS 64 KB + VGA BIOS 32 KB = boot_loader's 96 KB image)
# into the Arty's Quad-SPI configuration flash at 12 MB, where the boot loader reads it
# at power-up, together with the given PC bitstream at address 0 (one file, both regions; only the sectors they
# cover are erased). Then the PC bitstream is loaded again (programming the flash replaces the FPGA design with
# Vivado's flash-programming core).
# Why the bitstream too (13 Dec 2026): Vivado sets the S25FL128S's non-volatile quad-enable bit (CR1 bit 1) only
# when the file it programs holds a quad (SPI_BUSWIDTH 4) bitstream; a BIOS-only file - even written with
# -interface SPIx4, and with its .prm given - leaves the bit clear, and the x4 bitstream at 0 then never configures
# the FPGA at power-up (DONE stays low, no error; the board looked dead after a power cycle). Measured with
# core3-work/runs/flashdiag: CR1 = 02 after flash_bitstream.tcl, 00 after a BIOS-only flash_bios.tcl.
#   vivado -mode batch -nojournal -nolog -source hw/scripts/flash_bios.tcl -tclargs build/pc/arty_pc.bit [flash part]
# The flash part defaults to the Spansion S25FL128S found on this board (Vivado reports
# the detected chip if it differs); boards with the Micron N25Q128 of the Arty A7 board
# files use mt25ql128-spi-x1_x2_x4. Both support the READ (0x03) command the loader uses.
# The two images default to ours (make -C bios/sys; make -C bios/vga); the environment variables
# BIOS_IMG (64 KB, 0xF0000) and VGABIOS_IMG (32 KB, 0xC0000) select others.
if {[llength $argv] < 1} { error "usage: ... -tclargs <arty_pc.bit> \[cfgmem part\]" }
set bit  [file normalize [lindex $argv 0]]
set part [expr {[llength $argv] > 1 ? [lindex $argv 1] : "s25fl128sxxxxxx0-spi-x1_x2_x4"}]
set root [file normalize [file dirname [info script]]/../..]
set out  [file normalize $root/build/pc]
if {![file isfile $bit]} { error "no such bitstream: $bit" }

# ---- the image: BIOS then VGA BIOS, exactly 96 KB
set bios    $root/build/rom/sys/sysbios.bin
set vgabios $root/build/rom/vga/vgabios.bin
if {[info exists ::env(BIOS_IMG)]    && $::env(BIOS_IMG) ne ""}    { set bios    [file normalize $::env(BIOS_IMG)] }
if {[info exists ::env(VGABIOS_IMG)] && $::env(VGABIOS_IMG) ne ""} { set vgabios [file normalize $::env(VGABIOS_IMG)] }
foreach {f size} [list $bios 65536 $vgabios 32768] {
    if {![file isfile $f]} { error "no such image: $f" }
    if {[file size $f] != $size} { error "$f is [file size $f] bytes, expected $size" }
}
puts "BIOS image: $bios + $vgabios"
file mkdir $out
set fo [open $out/bios_flash.bin wb]
foreach f [list $bios $vgabios] {
    set fi [open $f rb]; puts -nonewline $fo [read $fi]; close $fi
}
close $fo
if {[file size $out/bios_flash.bin] != 98304} {
    error "BIOS image is [file size $out/bios_flash.bin] bytes, expected 98304"
}
# SPIx4 and the bitstream in the same file: see the header (quad-enable bit)
if {[file size $bit] > 0x00C00000} { error "bitstream would overlap the BIOS at 12 MB" }
write_cfgmem -force -format mcs -size 16 -interface SPIx4 -loadbit "up 0x00000000 $bit" \
    -loaddata "up 0x00C00000 $out/bios_flash.bin" -file $out/bios_flash.mcs

# ---- program it
open_hw_manager
connect_hw_server -allow_non_jtag
set targets [get_hw_targets *]
if {[llength $targets] == 0} { error "no JTAG targets found - is the Arty plugged in (micro-USB J10)?" }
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
set_property PROGRAM.FILES          [list $out/bios_flash.mcs] $mem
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
puts "FLASHED: bitstream at 0x00000000 + BIOS image at 0x00C00000 ($part)"

# ---- back to the PC
set_property PROGRAM.FILE $bit $dev
program_hw_devices $dev
puts "PROGRAMMED: $bit -> $dev"
close_hw_target
disconnect_hw_server
close_hw_manager
