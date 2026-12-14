#!/bin/sh
# D3 (docs/DIRECTDRAW.md section 7): the one-write display start, flip pending and the scan line status
# (tb_svga_dd.sv), in 640x480 and 1024x768: sim/svga_dd/run.sh [scanout.v] [asvga.v]  (other files: mutants)
cd "$(dirname "$0")" || exit 1
SC=${1:-../../hw/rtl/port/svga_scanout.v}; AS=${2:-../../hw/rtl/port/asvga.v}
rc=0
for m in M640 M1024; do
    rm -rf build_$m
    verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing --top-module tb_svga_dd -Mdir build_$m +define+$m \
        tb_svga_dd.sv "$SC" "$AS" ../../hw/rtl/port/async_fifo.v > build_$m.log 2>&1 || { tail -20 build_$m.log; exit 1; }
    echo "== $m"
    build_$m/Vtb_svga_dd | grep -v '^- ' | tail -12 | tee build_$m.out
    grep -q '^PASS' build_$m.out || rc=1
done
exit $rc
