#!/bin/sh
# pit8254 directed test (tb_pit.sv): sim/pit_test/run.sh   (pit.S is the whole-system PIT ROM for sim/pc_soc)
cd "$(dirname "$0")" || exit 1
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_pit -Mdir build \
    tb_pit.sv ../../hw/rtl/port/pit8254.v > build.log 2>&1 || { tail -20 build.log; exit 1; }
build/Vtb_pit "$@"
