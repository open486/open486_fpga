#!/bin/sh
# vga_core read buffer / prefetch against the previous vga_core (sim/vga_rd/vga_core_old.v), registers starting
# at 0 as on the FPGA (the old core leaves some unreset: with random start values old against old differs too):
#   sim/vga_rd/run.sh [out dir] [ops] [seed]
cd "$(dirname "$0")" || exit 1
O=${1:-build}; N=${2:-40000}; S=${3:-1}; mkdir -p "$O"
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing -DNOPS=$N --top-module tb_vga_rd_eq -Mdir $O/obj \
    tb_vga_rd_eq.v vga_core_old.v ../../hw/rtl/port/vga_core.v > $O/build.log 2>&1 || { grep -m10 -i error $O/build.log; exit 1; }
$O/obj/Vtb_vga_rd_eq +verilator+seed+$S | tail -12
# mutants (each must FAIL): no write invalidation of a held line, no pf_kill, machine not waiting for a prefetch,
# a read miss not waiting for the posted write, a read taken with the merge buffer open, a prefetch started with
# a write pending, chain-4 / odd-even plane from the wrong lane, no second-slot snoop, a snoop colliding with the
# second-slot write, merge byte enables kept across a hand-over, the posted write's second entry lost, a hand-over
# with both entries full
