#!/bin/sh
# mem_map unit test (tb_mem_map.sv): sim/mem_map/run.sh [+ops=N] [+seed=S]
cd "$(dirname "$0")" || exit 1
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_mem_map -Mdir build \
    tb_mem_map.sv ../../hw/rtl/port/mem_map.v > build.log 2>&1 || { tail -20 build.log; exit 1; }
build/Vtb_mem_map "$@"
