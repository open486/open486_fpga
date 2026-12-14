#!/bin/bash
# tb_blt2d -DEQ: blt2d.v against an earlier blt2d.v (git BASE, default newcore 3caf372) on the same inputs, outputs
# compared every clock; then mutants of the new file that must FAIL.   sim/blt2d/run_eq.sh [out dir] [BASE]
cd "$(dirname "$0")" || exit 1
O=${1:-build_eq}; B=${2:-3caf372}; mkdir -p "$O"; R=../../hw/rtl/port
git show $B:hw/rtl/port/blt2d.v | sed 's/^module blt2d /module blt2d_old /' > $O/blt2d_old.v
run() {  # name, blt2d file
    iverilog -g2012 -DEQ -DBLT_BRAM -o $O/$1.vvp tb_blt2d.v "$2" $O/blt2d_old.v || { echo "$1: BUILD FAILED"; return; }
    echo "$1: $(timeout 900 vvp -n $O/$1.vvp | grep -E '^EQ:|write beats' | tr '\n' ' ')"
}
run base $R/blt2d.v
sed 's/wire \[24:0\] left_4 = { left\[24\] ^ (a_dw == 24.hFFFFFC), left\[23:0\] - 24.d4 };/wire [24:0] left_4 = { left[24], left[23:0] - 24'"'"'d3 };/' $R/blt2d.v > $O/m_dec3.v
sed 's/lstart = { e\[24\], nb + { 22.d0, a0\[1:0\] } };/lstart = { e[24], nb };/' $R/blt2d.v > $O/m_nolo.v
for m in m_dec3 m_nolo; do cmp -s $O/$m.v $R/blt2d.v && { echo "$m: NOT APPLIED"; continue; }; run $m $O/$m.v; done
