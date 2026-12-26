# PCI link test (docs/LINK_TEST.md): the Arty bitstream for one link clock.
#   vivado -mode batch -source hw/link_test/build.tcl -tclargs 50        (25, 40, 50, 62.5, 75 or 100 MHz)
# -> build/link_test/<MHz>/lt_arty.bit; load it with hw/scripts/program.tcl (volatile: the PC in the flash stays)
array set F { 25 {10 40} 40 {8 20} 50 {10 20} 62.5 {10 16} 75 {9 12} 100 {8 8} }
set mhz [expr {[llength $argv] ? [lindex $argv 0] : 50}]
if {![info exists F($mhz)]} { error "link clock $mhz MHz: use one of [lsort -real [array names F]]" }
lassign $F($mhz) mult div
set root [file normalize [file join [file dirname [info script]] .. ..]]
set out $root/build/link_test/$mhz
file mkdir $out; cd $out
create_project -in_memory -part xc7a100tcsg324-1
set_param general.maxThreads 4
read_verilog [list $root/hw/link_test/lt_pattern.v $root/hw/link_test/lt_arty_core.v $root/hw/link_test/lt_arty_top.v \
    $root/hw/rtl/port/uart_rx.v $root/hw/rtl/port/uart_tx.v]
read_xdc $root/hw/link_test/lt_arty.xdc
synth_design -top lt_arty_top -generic KHZ=[expr {int($mhz * 1000)}] -generic MULT=$mult -generic DIV=$div
create_clock -name up_clk -period [expr {1000.0 / $mhz}] [get_ports up_clk]
# three unrelated clocks: the board's, the down link's, the up link's
set_clock_groups -asynchronous -group [get_clocks clk100] \
    -group [get_clocks -of_objects [get_pins {mm_dn/CLKOUT0 mm_dn/CLKOUT1}]] \
    -group [get_clocks -include_generated_clocks up_clk]
opt_design; place_design; route_design
report_timing_summary -file timing.rpt
report_utilization -file util.rpt
report_io -file io.rpt
report_drc -file drc.rpt
set wns [get_property SLACK [get_timing_paths -setup]]; set whs [get_property SLACK [get_timing_paths -hold]]
write_bitstream -force lt_arty.bit
puts "LINK_TEST $mhz MHz: WNS $wns WHS $whs -> $out/lt_arty.bit"
if {$wns < 0 || $whs < 0} { error "timing not met" }
