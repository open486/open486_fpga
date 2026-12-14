# Out-of-context synthesis of one FPU3N unit (docs/CORE3_FPU.md, "FPU3N unit interfaces") at 75 MHz.
#   vivado -mode batch -source ooc_fpu3n.tcl -tclargs REPO TOP [PERIOD]     (or core3-work/tools/remote_ooc.sh)
# Inputs are taken as flop outputs (input delay 0.6 ns), outputs as flop inputs (output delay 0.2 ns).
# stages.txt: per register group (cell name up to the first '_', within the unit's hierarchy), the logic levels of the
# worst 2000 end points and the worst slack.
set repo   [lindex $argv 0]
set top    [lindex $argv 1]
set period [expr {[llength $argv] > 2 ? [lindex $argv 2] : 13.333}]
set_part xc7a100tcsg324-1
set_param general.maxThreads 4
read_verilog [glob $repo/hw/rtl/fpu3/fpu3n_*.v $repo/hw/rtl/fpu3/fpu3_arith.v]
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
# cones.txt (fpu3n_div): LUTs in the fan-in cone of each register group's D / CE / R / S pins (cones overlap), and
# the LUTs that feed only that group
set fh [open cones.txt w]
array set own {}
foreach l [get_cells -hier -filter {REF_NAME =~ LUT*}] {
    set gs {}
    foreach c [get_cells -quiet -of [all_fanout -flat -endpoints_only [get_pins $l/O]]] {
        set g [lindex [split [lindex [split $c /] end] _] 0]
        if {[lsearch $gs $g] < 0} { lappend gs $g }
    }
    set k [join [lsort $gs] +]
    if {![info exists own($k)]} { set own($k) 0 }
    incr own($k)
}
foreach k [lsort [array names own]] { puts $fh [format "%5d  %s" $own($k) $k] }
close $fh
# util_placed.txt: after opt_design / place_design (LUT combining as the real build does it)
opt_design
place_design
report_utilization -file util_placed.txt
report_timing -max_paths 10 -nworst 1 -file timing_placed.txt
