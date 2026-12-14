#!/bin/sh
# ide_sd against an earlier commit's copy (tb_ide_eq.v: random hard disk commands, the registers compared after each):
#   run_ide_eq.sh [BASE, default 857ea12 - before K_CHECK / C_CHUNK were registered]
cd "$(dirname "$0")"; R=../../hw/rtl/port; B=${1:-857ea12}
mkdir -p build
git show "$B":hw/rtl/port/ide_sd.v | sed 's/^module ide_sd /module ide_sd_old /' > build/ide_sd_old.v || exit 1
iverilog -g2012 -o build/eq$$.vvp tb_ide_eq.v build/ide_sd_old.v $R/ide_sd.v $R/sd_host.v || exit 1
vvp -n build/eq$$.vvp | grep -E "commands|RESULT|:"; rm -f build/eq$$.vvp
