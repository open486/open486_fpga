#!/bin/sh
# The CD-ROM drive's testbench (tb_atapi.v): ide_sd + sd_host against the card model. Prints FAIL lines and the result.
#   run_atapi.sh [ide_sd.v]    (another ide_sd.v: a mutant); DEFS="-DNO_CD_AUDIO": the drive without CD_AUDIO
# (section 16 then checks that dwords 19-21 and region 3 are ignored)
cd "$(dirname "$0")"; R=../../hw/rtl/port; C=../common
mkdir -p build
iverilog -g2012 $DEFS -o build/atapi$$.vvp tb_atapi.v "${1:-$R/ide_sd.v}" $R/sd_host.v $C/sd_card_model.v || exit 1
vvp -n build/atapi$$.vvp +sd_quiet | grep -E "FAIL|PASS|ERROR|^  "; rm -f build/atapi$$.vvp
