#!/bin/sh
# tb_atapi.v with the ports through avalon_wait1r (sys100 V3, -DIOREG), then mutants of avalon_wait1r that must FAIL:
# the slave's read held three clocks (a second read event), the read data taken a clock early.
cd "$(dirname "$0")"; R=../../hw/rtl/port; C=../common; B=build/ioreg; mkdir -p $B
run() {  # name, avalon_wait1 file
    iverilog -g2012 -DIOREG -o $B/$1.vvp tb_atapi.v $R/ide_sd.v $R/sd_host.v $C/sd_card_model.v "$2" || { echo "$1: BUILD FAILED"; return; }
    r=$(vvp -n $B/$1.vvp +sd_quiet | grep -E "tb_atapi: (PASS|FAIL)"); echo "$1: $r"
}
run ioreg $R/avalon_wait1.v
sed 's/s_read          <= m_read \&\& rph != 2.d2;/s_read          <= m_read;/' $R/avalon_wait1.v > $B/m_rd3.v
sed 's/if (m_read \&\& rph == 2.d2) m_readdata <= s_readdata;/if (m_read \&\& rph == 2'"'"'d1) m_readdata <= s_readdata;/' $R/avalon_wait1.v > $B/m_early.v
for m in m_rd3 m_early; do cmp -s $B/$m.v $R/avalon_wait1.v && echo "$m: NOT APPLIED" || run $m $B/$m.v; done
