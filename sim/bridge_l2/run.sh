#!/bin/bash
# tb_bridge_l2 on ddr3_bridge (+ async_fifo), then mutants that must FAIL: a miss returning the cached (stale) line;
# a hit not loading the cached line.   sim/bridge_l2/run.sh [out dir]
cd "$(dirname "$0")" || exit 1
O=${1:-build}; mkdir -p "$O"; R=../../hw/rtl/port
DEPS=$R/async_fifo.v
run() {  # name, bridge file
    iverilog -g2012 ${DEF:+-D$DEF} -o $O/$1.vvp tb_bridge_l2.v "$2" $DEPS || { echo "$1: BUILD FAILED"; return; }
    echo "$1: $(timeout 600 vvp -n $O/$1.vvp | grep -E 'reads|tb_bridge_l2' | tr '\n' ' ')"
}
run base $R/ddr3_bridge.v
perl -0pe 's/if \(!got\) buf_data\[127:0\]   <= resp_data;/if (!got \&\& !fill) buf_data[127:0] <= resp_data;/' $R/ddr3_bridge.v > $O/m_stale.v
perl -0pe 's/S_L2CHK: begin\n                buf_data\[127:0\] <= l2_q;/S_L2CHK: begin/' $R/ddr3_bridge.v > $O/m_noload.v
for m in m_stale m_noload; do cmp -s $O/$m.v $R/ddr3_bridge.v && { echo "$m: NOT APPLIED"; continue; }; run $m $O/$m.v; done
