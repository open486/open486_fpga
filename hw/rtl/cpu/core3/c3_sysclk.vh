// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Core 3's clock: one build define, on its own - SYS75 (75 MHz), SYS80, SYS85, SYS90, SYS95 or SYS100. Any of them sets
// SYS1CLK: one clock for the CPU, the memory system and the devices (no CPU <-> system crossing); arty_pc_top.v picks the
// PLL and SYS_HZ from which one. (build_pc.tcl refuses two at once; in a sim the fastest wins.)
`ifndef C3_SYSCLK_VH
`define C3_SYSCLK_VH
`ifdef SYS75
`define SYS1CLK
`endif
`ifdef SYS80
`define SYS1CLK
`endif
`ifdef SYS85
`define SYS1CLK
`endif
`ifdef SYS90
`define SYS1CLK
`endif
`ifdef SYS95
`define SYS1CLK
`endif
`ifdef SYS100
`define SYS1CLK
`endif
`endif
