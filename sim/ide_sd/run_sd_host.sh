#!/bin/sh
# sd_host unit tests: each line one run; prints the PASS / FAIL lines
cd "$(dirname "$0")"; R=../../hw/rtl/port; C=../common
mkdir -p build
iverilog -g2012 -o build/sdh.vvp tb_sd_host.v $R/sd_host.v $C/sd_card_model.v || exit 1
iverilog -g2012 -DNOCARD -o build/sdh_nc.vvp tb_sd_host.v $R/sd_host.v || exit 1
iverilog -g2012 -Ptb.CLK3=1 -o build/sdh3.vvp tb_sd_host.v $R/sd_host.v $C/sd_card_model.v || exit 1
iverilog -g2012 -Ptb.CLK3=1 -Ptb.CLK4=1 -o build/sdh4.vvp tb_sd_host.v $R/sd_host.v $C/sd_card_model.v || exit 1
run() { echo "== $*"; vvp -n build/sdh.vvp +sd_quiet "$@" | grep -E "PASS|FAIL|ERROR|test\)|SDCLK|CSD" ; }
run +half=1
run +half=0
run +half=2 +sd_nac=40
run +half=1 +sd_sdsc
run +half=1 +sd_badrd=3
run +half=0 +sd_badrd=12
run +half=1 +sd_badwr=2
echo "== the card's size (CSD): SDHC 32 GB, 128 GB, 1 GB; SDSC 1 GB (READ_BL_LEN 9), 2 GB (10), 4 GB (11); no CMD9 answer; bad CSD CRC"
run +half=1 +sd_blocks=67108864
run +half=1 +sd_blocks=268435456
run +half=1 +sd_blocks=2097152
run +half=1 +sd_sdsc +sd_blocks=2097152
run +half=1 +sd_sdsc +sd_blocks=4194304 +sd_rbl=10
run +half=1 +sd_sdsc +sd_blocks=8388608 +sd_rbl=11
run +half=1 +sd_sdsc +sd_blocks=1003520
run +half=1 +sd_nocsd
run +half=1 +sd_badcsd
run +half=1 +sd_sdsc +sd_badcsd
echo "== CLK3 (clk / 3 and clk / 5: system clock above 50 MHz)"
vvp -n build/sdh3.vvp +sd_quiet +half=0 | grep -E "PASS|FAIL|ERROR|test\)|SDCLK"
vvp -n build/sdh3.vvp +sd_quiet +half=1 +sd_badrd=3 | grep -E "PASS|FAIL|ERROR|test\)"
echo "== CLK4 (clk / 4 and clk / 6: system clock above 75 MHz; half 0 must give high 2, low 2)"
vvp -n build/sdh4.vvp +sd_quiet +half=0 | grep -E "PASS|FAIL|ERROR|test\)|SDCLK"
vvp -n build/sdh4.vvp +sd_quiet +half=1 +sd_badrd=3 | grep -E "PASS|FAIL|ERROR|test\)|SDCLK"
iverilog -g2012 -DLIMREG -Ptb.CLK3=1 -Ptb.CLK4=1 -o build/sdh4r.vvp tb_sd_host.v $R/sd_host.v $C/sd_card_model.v || exit 1
echo "== CLK4 + rd_limit registered (as ide_sd: one clock late)"
for a in "+half=0" "+half=1 +sd_badrd=3" "+half=0 +sd_nac=40"; do vvp -n build/sdh4r.vvp +sd_quiet $a | grep -E "PASS|FAIL|ERROR|test\)"; done
echo "== no card"; vvp -n build/sdh_nc.vvp | grep -E "PASS|FAIL"
