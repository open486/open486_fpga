#!/bin/sh
# svga_scanout picture position test (tb_svga_pos.sv): sim/svga_pos/run.sh
cd "$(dirname "$0")" || exit 1
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_svga_pos -Mdir build \
    tb_svga_pos.sv ../../hw/rtl/port/svga_scanout.v ../../hw/rtl/port/async_fifo.v > build.log 2>&1 || { tail -20 build.log; exit 1; }
build/Vtb_svga_pos "$@"
