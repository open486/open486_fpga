# Out-of-context synthesis of core 3's x87 FPU (fpu3, docs/CORE3_FPU.md) at 75 MHz (13.333 ns): utilization per unit,
# the logic levels per stage (register groups by name), the worst paths.
#   cd RUN_DIR && vivado -mode batch -nojournal -nolog -source REPO/tools/core3/ooc_fpu3.tcl -tclargs REPO [TOP] [PERIOD]
# TOP: fpu3 (default), fpu3_arith, or fpu (the old FPU, for comparison).
set repo   [lindex $argv 0]
set top    [expr {[llength $argv] > 1 ? [lindex $argv 1] : "fpu3"}]
set period [expr {[llength $argv] > 2 ? [lindex $argv 2] : 13.333}]
set_part xc7a100tcsg324-1
set_param general.maxThreads 2
if {$top eq "fpu"} {
    read_verilog [list $repo/hw/rtl/fpu/fpu.v $repo/hw/rtl/fpu/fpu_arith.v $repo/hw/rtl/fpu/fpu_fpipe.v $repo/hw/rtl/fpu/fpu_decode.v]
} else {
    read_verilog [list $repo/hw/rtl/fpu3/fpu3.v $repo/hw/rtl/fpu3/fpu3_arith.v $repo/hw/rtl/fpu/fpu_decode.v]
}
synth_design -top $top -mode out_of_context -include_dirs [list $repo/hw/rtl/fpu $repo/hw/rtl/fpu3] -verilog_define SYNTHESIS \
    -flatten_hierarchy rebuilt
create_clock -period $period -name clk [get_ports clk]
set_input_delay 2.0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk}]
set_output_delay 2.0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_utilization -file util.txt
report_utilization -hierarchical -hierarchical_depth 2 -file hier.txt
report_timing -max_paths 40 -nworst 1 -file timing.txt
report_design_analysis -logic_level_distribution -file levels.txt
write_checkpoint -force post_synth.dcp
# stages: register groups by name (fpu3_arith's stage prefixes; the rest is the control)
set groups {
    {P0    "core/p_*"}
    {A1    "core/a1_*"}
    {A2    "core/a2_*"}
    {A3    "core/a3_*"}
    {M1-M3 "core/m1_* core/m2_* core/m3_*"}
    {M4    "core/m4_*"}
    {M5    "core/m5_*"}
    {D1-D2 "core/d1_* core/d2_*"}
    {R/OUT "core/rs_* core/o_* core/out_*"}
    {DV    "core/dv_*"}
    {SLOW  "core/w_* core/ss* core/swt* core/sr_*"}
}
set fh [open stages.txt w]
set seen {}
foreach g $groups {
    set name [lindex $g 0]
    set cells {}
    foreach pat [lindex $g 1] {
        if {$top eq "fpu3_arith"} { set pat [string range $pat 5 end] }
        foreach c [get_cells -hier -quiet -filter "IS_SEQUENTIAL && NAME =~ $pat"] { lappend cells $c }
    }
    if {[llength $cells] == 0} { continue }
    set seen [concat $seen $cells]
    set lv [get_timing_paths -quiet -to $cells -max_paths 3000 -nworst 1]
    set over 0; set maxl 0; set ws 1e9
    foreach p $lv { set l [get_property LOGIC_LEVELS $p]; if {$l > 12} { incr over }; if {$l > $maxl} { set maxl $l }
                    set s [get_property SLACK $p]; if {$s ne "" && $s < $ws} { set ws $s } }
    puts $fh [format "== %-6s %5d registers, max %2d levels, %4d end points > 12, worst slack %s" $name [llength $cells] $maxl $over $ws]
    set deep [lrange [lsort -command {apply {{a b} {expr {[get_property LOGIC_LEVELS $b] - [get_property LOGIC_LEVELS $a]}}}} $lv] 0 3]
    foreach p $deep {
        puts $fh [format "  %7.3f  L%-2d  %-50s -> %s" [get_property SLACK $p] [get_property LOGIC_LEVELS $p] \
            [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p]]
    }
}
# the control: everything else
set rest [get_cells -hier -quiet -filter "IS_SEQUENTIAL"]
set ctl {}
set sd [dict create]
foreach c $seen { dict set sd $c 1 }
foreach c $rest { if {![dict exists $sd $c]} { lappend ctl $c } }
if {[llength $ctl] > 0} {
    set lv [get_timing_paths -quiet -to $ctl -max_paths 3000 -nworst 1]
    set over 0; set maxl 0; set ws 1e9
    foreach p $lv { set l [get_property LOGIC_LEVELS $p]; if {$l > 12} { incr over }; if {$l > $maxl} { set maxl $l }
                    set s [get_property SLACK $p]; if {$s ne "" && $s < $ws} { set ws $s } }
    puts $fh [format "== %-6s %5d registers, max %2d levels, %4d end points > 12, worst slack %s" CTL [llength $ctl] $maxl $over $ws]
    set deep [lrange [lsort -command {apply {{a b} {expr {[get_property LOGIC_LEVELS $b] - [get_property LOGIC_LEVELS $a]}}}} $lv] 0 15]
    foreach p $deep {
        puts $fh [format "  %7.3f  L%-2d  %-50s -> %s" [get_property SLACK $p] [get_property LOGIC_LEVELS $p] \
            [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p]]
    }
}
close $fh
puts "OOC_DONE"
