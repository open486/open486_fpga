#!/bin/sh
# rtc146818 directed test (tb_rtc.sv): sim/rtc/run.sh
cd "$(dirname "$0")" || exit 1
verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_rtc -Mdir build \
    tb_rtc.sv ../../hw/rtl/port/rtc146818.v > build.log 2>&1 || { tail -20 build.log; exit 1; }
build/Vtb_rtc "$@"
