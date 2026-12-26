# Build the Arty A7-100T PC bitstream (non-project mode).
#
#   make -C sim/pc_soc image ROM=bios                # build/rom.hex (BIOS + VGA BIOS) and build/cfg.hex
#   mkdir -p build/pc && cd build/pc && BUILD=release vivado -mode batch -source ../../hw/scripts/build_pc.tcl
#
# Outputs build/pc/arty_pc.bit and reports.

set root [file normalize [file join [file dirname [info script]] .. ..]]
set out  [expr {[info exists ::env(PC_OUT)] ? [file normalize $::env(PC_OUT)] : "$root/build/pc"}]
file mkdir $out
file mkdir $out
cd $out

# Memory-init files are referenced by bare name; copy them next to the run first thing,
# so later edits to the sim build directory cannot leak into this bitstream.
# PC_IMAGE_DIR (environment): take them from there instead of sim/pc_soc/build (a simulation
# running there regenerates them with its own ROM / disk geometry)
set imgdir [expr {[info exists ::env(PC_IMAGE_DIR)] ? [file normalize $::env(PC_IMAGE_DIR)] : "$root/sim/pc_soc/build"}]
foreach name {rom.hex cfg.hex} {
    set f $imgdir/$name
    if {![file exists $f]} { error "missing $f - run: make -C sim/pc_soc image ROM=..." }
    file copy -force $f $out/$name
}

# BUILD (environment): a named configuration; DEFINES, if also set, are added to it.
#   release  the board build: L2 cache (256 KB), LiteDRAM, the memory pipe, block-RAM scanout / blitter buffers,
#            the lean TLB, area-optimized peripherals and FPU arithmetic, and an area
#            re-synthesis pass in opt_design
#   debug    release + PROFILE (sampling profiler on the UART) + UART_KBD (UART bytes typed as keys)
# Without BUILD, DEFINES / PERIPH_AREA / FPU_ARITH_AREA alone decide (the MIG when DDR3_LITE is absent).
if {[info exists ::env(BUILD)] && $::env(BUILD) ne ""} {
    set preset {L2_CACHE L2_256K SCAN_BRAM BLT_BRAM TLB_LEAN DDR3_LITE}
    switch -- $::env(BUILD) {
        release { }
        debug   { lappend preset PROFILE UART_KBD }
        default { error "BUILD=$::env(BUILD): use release or debug" }
    }
    if {[info exists ::env(DEFINES)]} { set preset [concat $preset [split $::env(DEFINES)]] }
    set ::env(DEFINES) [join [lsort -unique [lsearch -all -inline -not -exact $preset {}]] " "]
    set ::env(PERIPH_AREA) 1
    set ::env(FPU_ARITH_AREA) 1
    if {![info exists ::env(OPT_RESYNTH)]} { set ::env(OPT_RESYNTH) 1 }
    puts "BUILD $::env(BUILD): DEFINES=$::env(DEFINES)"
}

set part xc7a100tcsg324-1
create_project -in_memory -part $part
# DDR3_LITE in DEFINES: LiteDRAM (third_party/litedram) in place of the MIG
set ddr3_lite [expr {[info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] DDR3_LITE] >= 0}]
if {!$ddr3_lite} { source $root/hw/scripts/gen_mig.tcl }


# hw/rtl/pc_soc.f: the SoC's sources (the simulations read the same list)
set srcs [list $root/hw/rtl/top/arty_pc_top.v $root/hw/rtl/port/i2s_tx.v]
set fh [open $root/hw/rtl/pc_soc.f]
foreach line [split [read $fh] "\n"] {
    set f [string trim [regsub {#.*} $line ""]]
    if {$f eq ""} continue
    lappend srcs $root/$f
}
close $fh
if {$ddr3_lite} {
    lappend srcs $root/hw/rtl/port/ddr3_lite_app.v $root/hw/rtl/port/ddr3_lite_init.v $root/third_party/litedram/litedram_core.v
}
read_verilog $srcs
# Board constraints (hw/scripts/pc_xdc.tcl): EXTBOARD (define) = the VGA + USB + SD extension board on JB / JC / JD in place
# of the Pmod VGA (JB + JC) and the Pmod MicroSD (JA). AUDIO_I2S (define) = the Sound Blaster on an I2S DAC (Pmod I2S2:
# JA with EXTBOARD, else JD7-10); else (or AUDIO_SD) the sigma-delta outputs on the shield header. The release preset
# keeps today's layout and the sigma-delta: add EXTBOARD / AUDIO_I2S to it to switch.
source $root/hw/scripts/pc_xdc.tcl
set defl [expr {[info exists ::env(DEFINES)] ? [split $::env(DEFINES)] : {}}]
set audio_i2s [expr {[lsearch -exact $defl AUDIO_I2S] >= 0}]
foreach x [pc_xdc_files $root/hw/constraints $defl $ddr3_lite] { read_xdc $x }
# CPU_AREA (environment): area-optimized synthesis for the CPU only (the whole design in
# AreaOptimized mode turns the NE2000's receive FIFO register into an inverted-D flop the
# placer rejects)
# Costs timing: our core + FPU with it (58.2k LUTs) missed by 2.2 ns; without it (60.4k) H
# meets timing. (The older "AREA_OPTIMIZED_high" value was ignored by Vivado - plain synthesis.)
if {[info exists ::env(CPU_AREA)] && $::env(CPU_AREA) ne ""} {
    set fx [open $out/cpu_area.xdc w]
    puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells soc/cpu\]"
    close $fx
    read_xdc $out/cpu_area.xdc
}
# PERIPH_AREA (environment): area-optimized synthesis for the peripherals off the critical
# paths (sound, disk, PS/2 + timers + PIC, VGA, USB keyboard / mouse, SD) - our core + FPU +
# pipeline is at the edge of the device. Not the NE2000 (see above), the DDR3 parts or the CPU.
if {[info exists ::env(PERIPH_AREA)] && $::env(PERIPH_AREA) ne ""} {
    set fx [open $out/periph_area.xdc w]
    # (the SD host is inside soc/hdd_inst; soc/blt, the 2D blitter, and the small blocks after it added 3 Dec 2026)
    foreach c {soc/sb soc/hdd_inst soc/periph soc/vga_inst soc/ukbd soc/umouse soc/uports soc/scmux soc/vmux
               soc/blt soc/dbgmon soc/gp soc/loader soc/config_inst soc/nvflash} {
        puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells -quiet $c\]"
    }
    close $fx
    read_xdc $out/periph_area.xdc
}
# FPU_AREA (environment): also area-optimized synthesis for the FPU (18k LUTs, its paths are
# mostly multi-cycle) - for when the FPU build of our core is a few slices short.
# Not usable with core 2 (5 Dec 2026, build G4): -1,000 LUTs or so, but WNS -2.326 ns with over 2,000 failing
# endpoints - the FPU handshake on the pipeline-advance path gets slower, and the whole CPU front end with it.
if {[info exists ::env(FPU_AREA)] && $::env(FPU_AREA) ne ""} {
    set fx [open $out/fpu_area.xdc w]
    puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells -quiet soc/cpu/fpu_inst\]"
    close $fx
    read_xdc $out/fpu_area.xdc
}

# FPU_ARITH_AREA (environment): area-optimized synthesis for fpu_arith only - the sequential arithmetic unit, which
# the fast pipeline (fpu_fpipe) took the common adds / multiplies from; FPU_AREA on the whole FPU cost C4h2 over a
# nanosecond (its fast path and the core 2 interface are on the critical paths)
if {[info exists ::env(FPU_ARITH_AREA)] && $::env(FPU_ARITH_AREA) ne ""} {
    set fx [open $out/fpu_arith_area.xdc w]
    puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells -quiet soc/cpu/fpu_inst/core\]"
    # (core 3: the FPU is inside c3_commit's c3_fpu - only fpu.v's (FPU_OLD); fpu3_arith also carries the fast
    #  pipeline, on clk_cpu: not area-optimized)
    if {[info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] FPU_OLD] >= 0} {
        puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells -quiet soc/cpu/commit/fpu/fpx/fpu_inst/core\]"
    }
    close $fx
    read_xdc $out/fpu_arith_area.xdc
}

# Asynchronous board I/O and clock-domain crossings.
set fh [open $out/async.xdc w]
puts $fh {set_false_path -from [get_ports {ck_rst_n btn[*] sw[*] uart_rx qspi_dq1}]}
puts $fh {set_false_path -to   [get_ports {led[*] uart_tx qspi_cs_n qspi_dq0 qspi_dq2 qspi_dq3}]}
# clk_sys, clk_vga and the MIG's ui_clk are asynchronous to each other. Crossings:
#   clk_sys <-> clk_vga: vga_bridge toggle handshakes (payloads held stable for several
#                        destination cycles) and the reset synchronizers.
#   clk_sys <-> ui_clk:  ddr3_bridge's async FIFOs (gray pointers + 2-flop syncs;
#                        LUT-RAM words written >= 2 edges before their pointer is seen),
#                        the bridge reset synchronizer, and calib_done into the reset logic.
# (ui_clk comes from the MIG's MMCM, which is fed by our clk200, so Vivado would otherwise
# time these paths as related clocks.)
# SYS75 / SYS80 / SYS85 / SYS90 / SYS95 / SYS100 (with CORE3; one of them, on its own - hw/rtl/cpu/core3/c3_sysclk.vh):
# the system clock is the CPU's (pll_c CLKOUT0); mmcm CLKOUT1 is unused.
set sysclk {}
if {[info exists ::env(DEFINES)]} {
    foreach d {SYS75 SYS80 SYS85 SYS90 SYS95 SYS100} { if {[lsearch -exact [split $::env(DEFINES)] $d] >= 0} { lappend sysclk $d } }
}
if {[llength $sysclk] > 1} { error "DEFINES: one clock define only, not [join $sysclk { + }] (SYS90 alone builds 90 MHz)" }
set sys75 [expr {[llength $sysclk] == 1}]
# CPU586 (with CORE3, a define on its own like the clock ones): the Pentium personality (CPUID family 5, CR4.TSD,
# RDTSC / RDMSR / WRMSR, CMPXCHG8B - core3-work/runs/pentium_spec.md); without it the CPU is the 486
set cpu586 [expr {[info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] CPU586] >= 0}]
if {$cpu586 && !([info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] CORE3] >= 0)} { error "DEFINES: CPU586 needs CORE3" }
puts "CPU: [expr {$cpu586 ? {Pentium (CPU586: family 5 model 2 stepping C)} : {486}}][expr {[llength $sysclk] ? ", clock [lindex $sysclk 0]" : ""}]"
# DDR1CLK (SYS100 + DDR3_LITE): the CPU / system clock is the DDR3 controller's (LiteDRAM's PLL): same-clock paths, all timed
# normally - no datapath-only limits between clk_sys / clk_cpu and clk_ui (they would lift the clock's own requirement)
set ddr1clk [expr {[info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] DDR1CLK] >= 0}]
if {$ddr1clk && !($sysclk eq "SYS100" && $ddr3_lite)} { error "DEFINES: DDR1CLK needs SYS100 and DDR3_LITE" }
if {$ddr1clk} {
    puts $fh {set clk_sys [get_clocks -of_objects [get_pins ddr_lite/PLLE2_ADV/CLKOUT1]]}
} elseif {$sys75} {
    puts $fh {set clk_sys [get_clocks -of_objects [get_pins pll_c/CLKOUT0]]}
} else {
    puts $fh {set clk_sys [get_clocks -of_objects [get_pins mmcm/CLKOUT1]]}
}
puts $fh {set clk_vga [get_clocks -of_objects [get_pins {mmcm_v/CLKOUT0 mmcm_v/CLKOUT1}]]}
# The two pixel clocks meet at the BUFGMUX; only one drives the VGA logic at a time.
puts $fh {set_clock_groups -physically_exclusive -group [get_clocks -of_objects [get_pins mmcm_v/CLKOUT0]] -group [get_clocks -of_objects [get_pins mmcm_v/CLKOUT1]]}
if {$ddr1clk} {
    puts $fh {set clk_ui  $clk_sys}
} elseif {$ddr3_lite} {
    # (DDR3_LITE: ui_clk is LiteDRAM's sys_clk, from its PLL fed by the board clock)
    puts $fh {set clk_ui  [get_clocks -of_objects [get_nets ui_clk]]}
} else {
    puts $fh {set clk_ui  [get_clocks -of_objects [get_pins mig/ui_clk]]}
}
puts $fh {set_clock_groups -asynchronous -group $clk_vga -group [list $clk_sys $clk_ui]}
# clk_usb <-> clk_sys: usb_keyboard's toggle handshake (report held >= 1 ms) and LED status.
puts $fh {set clk_usb [get_clocks -of_objects [get_pins mmcm/CLKOUT4]]}
puts $fh {set_clock_groups -asynchronous -group $clk_usb -group [list $clk_sys $clk_ui $clk_vga]}
# SVGA pixel clock: mmcm_v CLKOUT0 / mmcm CLKOUT5 / mmcm_v CLKOUT2 through two BUFGMUXes, one at a time.
# Crossings into it: the scanout's async FIFO (from ui_clk), quasi-static mode registers
# and the palette RAM (from clk_sys; written while not displayed or between pixels).
puts $fh {set clk_s40 [get_clocks -of_objects [get_pins mmcm/CLKOUT5]]}
puts $fh {set clk_s67 [get_clocks -of_objects [get_pins mmcm_v/CLKOUT2]]}
puts $fh {set_clock_groups -physically_exclusive -group [get_clocks -of_objects [get_pins mmcm_v/CLKOUT0]] -group $clk_s40 -group $clk_s67}
puts $fh {set_clock_groups -asynchronous -group [list $clk_s40 $clk_s67] -group [list $clk_sys $clk_ui $clk_usb [get_clocks -of_objects [get_pins mmcm_v/CLKOUT1]]]}
# clk_sys <-> ui_clk: datapath-only limits instead of a false path, so the gray pointers
# stay skew-bounded and the FIFO's LUT-RAM words arrive well before their pointers.
if {!$ddr1clk} {
    puts $fh {set_max_delay -datapath_only 10.0 -from $clk_sys -to $clk_ui}
    puts $fh {set_max_delay -datapath_only 10.0 -from $clk_ui  -to $clk_sys}
}
# CORE3: the CPU (pll_c CLKOUT0, 75 MHz) and the x87 FPU (pll_c CLKOUT1) in their own domains. Crossings:
#   clk_cpu <-> clk_sys: c3_cross (two async FIFOs: gray pointers + 2-flop syncs, LUT-RAM words written >= 2 edges
#                        before their pointer is seen), its reset synchronizer, the 2-flop level syncs (shutdown,
#                        IRQ 13, IF) and the quasi-static diagnostics sampled on clk_sys
#   clk_fpu <-> clk_cpu (and clk_sys): the FPU's async FIFOs (c3_fpu, core 3 step 5)
#   clk_cpu <-> ui_clk:  (bus75: the DDR3 bridge is on clk_cpu) ddr3_bridge's async FIFOs and reset synchronizer;
#   clk_cpu <-> clk_sys also: avm_cross (the device masters, our VGA's DDR3 master), the IRQ lines, the ASVGA bank
#                        window / write-combining levels, the PIC / debug-monitor diagnostics
# Datapath-only limits (skew-bounded gray pointers) between those; asynchronous to everything else.
set core3 [expr {[info exists ::env(DEFINES)] && [lsearch -exact [split $::env(DEFINES)] CORE3] >= 0}]
if {$core3} {
    if {$ddr1clk} { puts $fh {set clk_cpu $clk_sys} } else { puts $fh {set clk_cpu [get_clocks -of_objects [get_pins pll_c/CLKOUT0]]} }
    if {!$sys75} {
        # (SYS75: clk_sys is clk_cpu - same-clock paths, timed normally; its other limits are set above)
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_cpu -to $clk_sys}
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_sys -to $clk_cpu}
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_cpu -to $clk_ui}
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_ui  -to $clk_cpu}
        puts $fh {set_clock_groups -asynchronous -group $clk_cpu -group [list $clk_vga $clk_usb $clk_s40 $clk_s67]}
    }
    # (FPU_OLD: fpu.v in its own domain, pll_c CLKOUT1; else the FPU (fpu3 / FPU3N) runs on clk_cpu - docs/CORE3_FPU.md)
    if {[lsearch -exact [split $::env(DEFINES)] FPU_OLD] >= 0} {
        puts $fh {set clk_fpu [get_clocks -of_objects [get_pins pll_c/CLKOUT1]]}
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_fpu -to $clk_cpu}
        puts $fh {set_max_delay -datapath_only 10.0 -from $clk_cpu -to $clk_fpu}
        if {!$sys75} {
            puts $fh {set_max_delay -datapath_only 10.0 -from $clk_fpu -to $clk_sys}
            puts $fh {set_max_delay -datapath_only 10.0 -from $clk_sys -to $clk_fpu}
        }
        puts $fh {set_clock_groups -asynchronous -group $clk_fpu -group [list $clk_vga $clk_ui $clk_usb $clk_s40 $clk_s67]}
    }
}
# AUDIO_I2S: clk_i2s (mmcm_v CLKOUT3, the DAC's MCLK) <-> clk_sys: i2s_tx's toggle handshake (2-flop syncs; the
# sample registers held stable >= 2 destination edges before they are copied). Both come from the board oscillator, so
# Vivado would time them as related clocks: datapath-only limits; no other paths into clk_i2s.
if {$audio_i2s} {
    puts $fh {set clk_i2s [get_clocks -of_objects [get_pins mmcm_v/CLKOUT3]]}
    puts $fh {set_max_delay -datapath_only 10.0 -from $clk_sys -to $clk_i2s}
    puts $fh {set_max_delay -datapath_only 10.0 -from $clk_i2s -to $clk_sys}
}
close $fh

# MEM_AREA (environment): area-optimized synthesis for the memory unit (caches, TLB, memory pipe) and the DDR3
# parts (bridge, LiteDRAM, its init / app ports). Read before synthesis (until 5 Dec 2026 it came after and had no
# effect). Not in the release preset: applied, it costs +98 LUTs (synthesis S3 57,579 vs S4 57,481, 5 Dec 2026 - the
# kept block boundary costs more than the area strategy saves).
if {[info exists ::env(MEM_AREA)] && $::env(MEM_AREA) ne "" && $::env(MEM_AREA) ne "0"} {
    set fx [open $out/mem_area.xdc w]
    foreach c {soc/cpu/mem soc/ddr ddr_lite ddr_init ddr_app} {
        puts $fx "set_property BLOCK_SYNTH.STRATEGY {AREA_OPTIMIZED} \[get_cells -quiet $c\]"
    }
    close $fx
    read_xdc $out/mem_area.xdc
}
# SYNTH_DIRECTIVE (environment): e.g. AreaOptimized_high when a debug build does not place
set sdir [expr {[info exists ::env(SYNTH_DIRECTIVE)] ? $::env(SYNTH_DIRECTIVE) : "Default"}]
# DEFINES (environment): Verilog defines, e.g. NO_NE2000
set vdefs {}
if {[info exists ::env(DEFINES)] && $::env(DEFINES) ne ""} { set vdefs [list -verilog_define $::env(DEFINES)] }
synth_design -top arty_pc_top -part $part -directive $sdir {*}$vdefs \
    -include_dirs [list $root/hw/rtl/fpu $root/hw/rtl/fpu3 $root/hw/rtl/cpu/core2 $root/hw/rtl/cpu/core3]
# Applied after synthesis: the MIG's clocks only exist once its netlist is linked in.
read_xdc $out/async.xdc
# (sys100 X1) c3_slow's ALU takes two clocks (its registers r_* hold from st 1 to st 10, where a_* are loaded). Not r_k / r_al / st.
set slf [get_cells -hier -regexp {.*exec/slow/r_(op|sz|a|b|cnt|fin)_reg.*}]
set slt [get_cells -hier -regexp {.*exec/slow/a_(lo|fl|fm)_reg.*}]
puts "slow ALU two-clock path: [llength $slf] -> [llength $slt] registers"
if {[llength $slf] < 60 || [llength $slt] < 30} { error "slow ALU registers not found" }
set_multicycle_path 2 -setup -from $slf -to $slt
set_multicycle_path 1 -hold  -from $slf -to $slt
write_checkpoint -force post_synth.dcp
report_utilization -file post_synth_util.rpt
# SYNTH_ONLY (environment): stop here, with the utilization by module (measuring an area change: ~20 min, not ~1 h)
if {[info exists ::env(SYNTH_ONLY)] && $::env(SYNTH_ONLY) ne ""} {
    report_utilization -hierarchical -hierarchical_depth 5 -file post_synth_hier.rpt
    exit 0
}

# The write->TLB path is ~23 logic levels at 20 ns: use the stronger directives and a
# post-route phys_opt pass (a few minutes longer, a few tenths of a ns of slack).
opt_design -directive Explore
# (area: merge equivalent control sets / drivers - about -1,000 LUTs before placement, area audit 23 Nov 2026;
#  OPT_MERGE=0 leaves it out)
if {![info exists ::env(OPT_MERGE)] || $::env(OPT_MERGE) != "0"} {
    opt_design -control_set_merge -merge_equivalent_drivers
}
# OPT_RESYNTH (environment): opt_design -resynth_area - re-synthesizes the netlist for area, -1,131 LUTs after routing (F1 vs E6b)
# (5 Dec 2026). On in the release preset. Not known to cause any fault: build F1 (E6b + this alone) once took a #GP in
# GDI.EXE in CrystalMark's 2D test (EIP 0026:1044, one byte into "66 81 EB" sub ebx, 10000h), but the 2D test then
# passed repeatedly on the same bitstream and E6b passed it once - the cause is unknown (likely a rare CPU-side bug).
if {[info exists ::env(OPT_RESYNTH)] && $::env(OPT_RESYNTH) ne "" && $::env(OPT_RESYNTH) ne "0"} {
    opt_design -resynth_area
}
# PLACE_DIRECTIVE (environment): another placer strategy (e.g. when a build is a few slices short)
# PLACE_OVER (ns, optional): the CPU clock gets that much extra setup uncertainty for the placement and the first physical
# optimization, taken off again before the routing: the router lost 0.3-0.5 ns against the placer's estimate at 100 MHz
set over [expr {[info exists ::env(PLACE_OVER)] ? $::env(PLACE_OVER) : ""}]
set over_clk [expr {$ddr1clk ? [get_clocks -of_objects [get_pins ddr_lite/PLLE2_ADV/CLKOUT1]] : [get_clocks clk_cpu_unbuf]}]
if {$over ne ""} { set_clock_uncertainty -setup $over $over_clk }
place_design -directive [expr {[info exists ::env(PLACE_DIRECTIVE)] ? $::env(PLACE_DIRECTIVE) : "ExtraTimingOpt"}]
phys_opt_design -directive AggressiveExplore
if {$over ne ""} { set_clock_uncertainty -setup 0 $over_clk }
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore
write_checkpoint -force post_route.dcp

report_utilization           -file post_route_util.rpt
report_timing_summary -max_paths 10 -file post_route_timing.rpt
report_cdc -details          -file post_route_cdc.rpt
report_drc                   -file post_route_drc.rpt

set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "TIMING: WNS=$wns ns WHS=$whs ns"
if {$wns < 0 || $whs < 0} {
    puts "ERROR: timing not met"
    exit 1
}

write_bitstream -force arty_pc.bit
puts "BITSTREAM: $out/arty_pc.bit"
