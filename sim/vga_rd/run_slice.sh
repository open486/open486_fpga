#!/bin/bash
# vga_core behind pc_soc's register slices (vslice on the memory window, gslice on the DDR3 master) against vga_core
# alone, then mutants that must FAIL: sim/vga_rd/run_slice.sh [out dir] [ops] [seed]
cd "$(dirname "$0")" || exit 1
O=${1:-build_slice}; N=${2:-40000}; S=${3:-1}; mkdir -p "$O"
R=../../hw/rtl/port
run() {  # name, extra verilator args / files
    local n=$1; shift
    verilator --binary -j 4 -Wno-fatal -Wno-lint -Wno-style --timing -DNOPS=$N --top-module tb_vga_slice_eq -Mdir $O/$n \
        "$@" tb_vga_slice_eq.v $R/vga_core.v $R/avm_slice2.v > $O/$n.build.log 2>&1 || { echo "$n: BUILD FAILED"; grep -m5 -i error $O/$n.build.log; return; }
    timeout 300 $O/$n/Vtb_vga_slice_eq +verilator+seed+$S > $O/$n.log 2>&1 || echo "RESULT: FAIL (exit $?, 124 = hung, killed after 300 s)" >> $O/$n.log
    printf '%-14s %s | %s\n' $n "$(grep RESULT $O/$n.log)" "$(grep 'DUT clocks' $O/$n.log)"
}
run base
# mutant slices (module avm_slice2_m): the second entry (taken while one waits) lost; the master let in when full
sed 's/^module avm_slice2 /module avm_slice2_m /; s/2.b10: begin if (n == 2.d0) e0 <= in; else e1 <= in;/2'"'"'b10: begin if (n == 2'"'"'d0) e0 <= in;/' $R/avm_slice2.v > $O/slice_lose.v
sed 's/^module avm_slice2 /module avm_slice2_m /; s/assign m_waitrequest = n == 2.d2;/assign m_waitrequest = 1'"'"'b0;/' $R/avm_slice2.v > $O/slice_full.v
# mutant core (module vga_core_m): a port access taken ahead of a waiting memory command
sed 's/^module vga_core /module vga_core_m /; s/wire take_i = state == S_IDLE \&\& !(m_read || m_write) \&\& /wire take_i = state == S_IDLE \&\& /; s/wire take_m = state == S_IDLE \&\& (m_write || m_read);/wire take_m = state == S_IDLE \&\& (m_write || m_read) \&\& !(i_read || i_write);/' $R/vga_core.v > $O/core_iprio.v
for f in slice_lose slice_full; do cmp -s $O/$f.v $R/avm_slice2.v && echo "$f: NOT APPLIED"; done
grep -q "take_m = state == S_IDLE && (m_write || m_read) && !(i_read" $O/core_iprio.v || echo "core_iprio: NOT APPLIED"
run m_slice_lose -DSLICE=avm_slice2_m $O/slice_lose.v
run m_slice_full -DSLICE=avm_slice2_m $O/slice_full.v
run m_core_iprio -DCORE1=vga_core_m $O/core_iprio.v
