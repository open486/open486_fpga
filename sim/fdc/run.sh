#!/bin/sh
# The floppy controller's test (tb_fdc.v): sim/fdc/run.sh [+seed=N]    FDC=<fdc.v>: another version (a mutant)
cd "$(dirname "$0")" || exit 1; R=../../hw/rtl/port; B=build$TAG; mkdir -p $B
verilator --binary -j 8 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb -Mdir $B +define+FLOPPY +define+FDC +define+CD_AUDIO \
    tb_fdc.v ${FDC:-$R/fdc.v} $R/ide_sd.v $R/sd_host.v $R/dma8237.v ../common/sd_card_model.v > $B.log 2>&1 || { grep Error $B.log | head -20; exit 1; }
$B/Vtb +sd_quiet "$@" | grep -E "FAIL|PASS|ERROR|^ "
