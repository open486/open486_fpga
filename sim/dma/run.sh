#!/bin/sh
# dma8237 test (tb_dma.sv): sim/dma/run.sh [+seed=N]
cd "$(dirname "$0")" || exit 1
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_dma -Mdir build \
    tb_dma.sv ../../hw/rtl/port/dma8237.v > build.log 2>&1 || { tail -20 build.log; exit 1; }
build/Vtb_dma "$@"
