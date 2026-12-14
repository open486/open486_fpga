# Out-of-context synthesis of FPU3N control (fpu3n_ctl) or the whole FPU3N (fpu3n) at 75 MHz; as ooc_fpu3n.tcl + fpu_decode.
#   vivado -mode batch -source ooc_fpu3n.tcl -tclargs REPO TOP [PERIOD]     (or core3-work/tools/remote_ooc.sh)
# Inputs are taken as flop outputs (input delay 0.6 ns), outputs as flop inputs (output delay 0.2 ns).
# stages.txt: per register group (cell name up to the first '_', within the unit's hierarchy), the logic levels of the
# worst 2000 end points and the worst slack.
set repo   [lindex $argv 0]
set top    [lindex $argv 1]
set period [expr {[llength $argv] > 2 ? [lindex $argv 2] : 13.333}]
set_part xc7a100tcsg324-1
set_param general.maxThreads 4
read_verilog [concat [glob $repo/hw/rtl/fpu3/fpu3n_*.v] [list $repo/hw/rtl/fpu3/fpu3n.v $repo/hw/rtl/fpu/fpu_decode.v]]
synth_design -top $top -mode out_of_context -include_dirs [list $repo/hw/rtl/fpu $repo/hw/rtl/fpu3] -verilog_define SYNTHESIS \
    -flatten_hierarchy rebuilt
create_clock -period $period -name clk [get_ports clk]
set_input_delay 0.6 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 0.2 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file util.txt
report_utilization -hierarchical -hierarchical_depth 3 -file hier.txt
report_timing -max_paths 40 -nworst 1 -file timing.txt
report_design_analysis -logic_level_distribution -file levels.txt
set fh [open stages.txt w]
set paths [get_timing_paths -max_paths 4000 -nworst 1 -setup]
array set lv {}; array set sl {}; array set nn {}
foreach p $paths {
    set ep [get_property ENDPOINT_PIN $p]
    set c [lindex [split $ep /] end-1]
    if {[get_ports -quiet $ep] ne ""} { set g "OUT" } else {
        set cell [get_cells -quiet -of [get_pins -quiet $ep]]
        set nm [lindex [split $cell /] end]
        set g [lindex [split $nm _] 0]
    }
    set l [get_property LOGIC_LEVELS $p]; set s [get_property SLACK $p]
    if {![info exists lv($g)] || $l > $lv($g)} { set lv($g) $l }
    if {![info exists sl($g)] || $s < $sl($g)} { set sl($g) $s }
    if {![info exists nn($g)]} { set nn($g) 0 }
    if {$l > 12} { incr nn($g) }
}
foreach g [lsort [array names lv]] {
    puts $fh [format "== %-10s max %2d levels, %4d end points > 12, worst slack %.3f" $g $lv($g) $nn($g) $sl($g)]
}
close $fh
# deep.txt: for each group, the deepest path's nets (to see where the levels go)
set fh [open deep.txt w]
array set done {}
foreach p [get_timing_paths -max_paths 4000 -nworst 1 -setup -filter {LOGIC_LEVELS > 12}] {
    set ep [get_property ENDPOINT_PIN $p]
    set cell [get_cells -quiet -of [get_pins -quiet $ep]]
    set g [lindex [split [lindex [split $cell /] end] _] 0]
    if {[info exists done($g)] && $done($g) >= 2} continue
    if {![info exists done($g)]} { set done($g) 0 }
    incr done($g)
    set nets {}
    foreach n [get_nets -quiet -of $p] { lappend nets [lindex [split $n /] end] }
    puts $fh "$g L[get_property LOGIC_LEVELS $p] [get_property STARTPOINT_PIN $p] -> $ep"
    puts $fh "    $nets"
}
close $fh
