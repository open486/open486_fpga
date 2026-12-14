# (FPU redesign, docs/CORE3_FPU.md) core 3 with fpu3 on the CPU's clock: ooc_core3_s5.tcl without the clk_fpu domain.
# Out-of-context synthesis of core 3 with the x87 FPU (build step 5): the CPU at 75 MHz (clk, 13.333 ns), the FPU in
# asynchronous clock groups.
#   cd core3-work/ooc/RUN && vivado -mode batch -nojournal -nolog -source ../../tools/ooc_core3_s5.tcl -tclargs CORE3_REPO
# Writes timing.txt, timing_fpu.txt, levels.txt, util.txt, stages.txt (as ooc_core3.tcl; plus "fpif" = c3_fpu's CPU side
# and "fpu" = the FPU domain, which is reported against its own clock).
set repo [lindex $argv 0]
set top  [expr {[llength $argv] > 1 ? [lindex $argv 1] : "cpu_core3"}]
set_part xc7a100tcsg324-1
foreach f [glob -nocomplain $repo/hw/rtl/cpu/core3/*.v $repo/hw/rtl/cpu/*.v $repo/hw/rtl/cpu/core/cpu_alu.v $repo/hw/rtl/cpu/core/cpu_muldiv.v $repo/hw/rtl/cpu/core/cpu_io.v $repo/hw/rtl/fpu/*.v $repo/hw/rtl/fpu3/*.v] { read_verilog $f }
synth_design -top $top -mode out_of_context -include_dirs [list $repo/hw/rtl/cpu/core3 $repo/hw/rtl/cpu/core2 $repo/hw/rtl/cpu $repo/hw/rtl/fpu $repo/hw/rtl/fpu3] -verilog_define SYNTHESIS -flatten_hierarchy rebuilt
create_clock -period 13.333 -name clk [get_ports clk]
set_input_delay 2.0 -clock clk [get_ports -filter {DIRECTION == IN && NAME != clk && NAME != clk_fpu}]
set_output_delay 2.0 -clock clk [get_ports -filter {DIRECTION == OUT}]
report_timing -max_paths 50 -nworst 1 -sort_by group -group clk -file timing.txt
report_design_analysis -logic_level_distribution -file levels.txt
report_utilization -hierarchical -hierarchical_depth 3 -file util.txt
write_checkpoint -force post_synth.dcp
set fh [open stages.txt w]
foreach h {fetch dec agu dmem exec commit fpif fpu regs mem} {
    switch $h {
        commit  { set f "IS_SEQUENTIAL && NAME =~ commit/* && NAME !~ commit/fpu/*" }
        fpif    { set f "IS_SEQUENTIAL && NAME =~ commit/fpu/* && NAME !~ commit/fpu/fpx/*" }
        fpu     { set f "IS_SEQUENTIAL && NAME =~ commit/fpu/fpx/*" }
        default { set f "IS_SEQUENTIAL && NAME =~ $h/*" }
    }
    set cells [get_cells -hier -quiet -filter $f]
    if {[llength $cells] == 0} { continue }
    set paths [get_timing_paths -quiet -to $cells -max_paths 12 -nworst 1]
    set lv [get_timing_paths -quiet -to $cells -max_paths 2000 -nworst 1]
    set over 0; set maxl 0; set ws 1e9
    foreach p $lv { set l [get_property LOGIC_LEVELS $p]; if {$l > 12} { incr over }; if {$l > $maxl} { set maxl $l }; set s [get_property SLACK $p]; if {$s ne "" && $s < $ws} { set ws $s } }
    puts $fh "== $h: [llength $cells] registers; of the worst [llength $lv] end points $over have > 12 levels (max $maxl), worst slack $ws"
    set deep [lrange [lsort -command {apply {{a b} {expr {[get_property LOGIC_LEVELS $b] - [get_property LOGIC_LEVELS $a]}}}} $lv] 0 5]
    foreach p $deep {
        puts $fh [format "  deep %7.3f  L%-2d  %-60s -> %s" [get_property SLACK $p] [get_property LOGIC_LEVELS $p] \
            [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p]]
    }
    foreach p $paths {
        puts $fh [format "  %7.3f  L%-2d  %-60s -> %s" [get_property SLACK $p] [get_property LOGIC_LEVELS $p] \
            [get_property STARTPOINT_PIN $p] [get_property ENDPOINT_PIN $p]]
    }
}
close $fh
puts "OOC_DONE"
