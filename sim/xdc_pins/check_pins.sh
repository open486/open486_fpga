#!/bin/bash
# sim/xdc_pins/check_pins.sh [work dir]: the pin-map check (check_pins.py) on the real constraints, then on mutated copies
# that must fail. Work dir (mutant copies) default sim/xdc_pins/build.
set -u
cd "$(dirname "$0")/../.."
O=${1:-sim/xdc_pins/build}; mkdir -p "$O"
rc=0
echo "== the constraints as they are"
python3 sim/xdc_pins/check_pins.py || rc=1
mut() {     # mut <name> <file> <sed expression>
    rm -rf "$O/$1"; cp -r hw/constraints "$O/$1"
    sed -i "$3" "$O/$1/$2"
    cmp -s "hw/constraints/$2" "$O/$1/$2" && { echo "  $1: the mutation did not apply"; rc=1; return; }
    if python3 sim/xdc_pins/check_pins.py --cdir "$O/$1" > "$O/$1.out"; then echo "  $1: SURVIVED"; rc=1
    else echo "  $1: fails as it should ($(grep -c '^FAIL ' "$O/$1.out") define sets)"; fi
}
echo "== mutants (each must fail)"
mut gb_swap      arty_extboard.xdc   's/vga_b\[/vga_X[/; s/vga_g\[/vga_b[/; s/vga_X\[/vga_g[/'
mut sd_dat_order arty_extboard.xdc   's/PACKAGE_PIN E2 /PACKAGE_PIN Q9 /; s/PACKAGE_PIN D2 /PACKAGE_PIN E2 /; s/PACKAGE_PIN Q9 /PACKAGE_PIN D2 /'
mut sd_clk_cmd   arty_extboard.xdc   's/PACKAGE_PIN T13/PACKAGE_PIN Q9/; s/PACKAGE_PIN U13/PACKAGE_PIN T13/; s/PACKAGE_PIN Q9/PACKAGE_PIN U13/'
mut i2s_on_jd    arty_audio_i2s_ja.xdc 's/G13/E2/'
mut i2s_lr_sclk  arty_audio_i2s_jd.xdc 's/PACKAGE_PIN D2 /PACKAGE_PIN Q9 /; s/PACKAGE_PIN H2 /PACKAGE_PIN D2 /; s/PACKAGE_PIN Q9 /PACKAGE_PIN H2 /'
mut sd_on_ja     arty_extboard.xdc   's/PACKAGE_PIN T13/PACKAGE_PIN D12/'
mut extra_on_ja  arty_extboard.xdc   '$a set_property -dict { PACKAGE_PIN K16 IOSTANDARD LVCMOS33 } [get_ports spare_ja10]'
mut xsmt_pin     arty_audio_i2s_xsmt.xdc 's/K16/A18/'
mut old_vga      arty_vga.xdc        's/vga_g\[0\]/vga_b[9]/'
# the selection itself: EXTBOARD ignored
rm -rf "$O/sel"; mkdir -p "$O/sel"; sed 's/set ext \[expr .*/set ext 0/' hw/scripts/pc_xdc.tcl > "$O/sel/pc_xdc.tcl"
if python3 sim/xdc_pins/check_pins.py --xdc-tcl "$O/sel/pc_xdc.tcl" > "$O/sel.out"; then echo "  sel_no_ext: SURVIVED"; rc=1
else echo "  sel_no_ext: fails as it should ($(grep -c '^FAIL ' "$O/sel.out") define sets)"; fi
# I2S_XSMT ignored: JA10 driven on every AUDIO_I2S + EXTBOARD build (it would fight a Pmod I2S2's ADC output)
rm -rf "$O/xsa"; mkdir -p "$O/xsa"; sed 's/lsearch -exact $defl I2S_XSMT/lsearch -exact $defl AUDIO_I2S/' hw/scripts/pc_xdc.tcl > "$O/xsa/pc_xdc.tcl"
cmp -s hw/scripts/pc_xdc.tcl "$O/xsa/pc_xdc.tcl" && { echo "  xsmt_always: the mutation did not apply"; rc=1; }
if python3 sim/xdc_pins/check_pins.py --xdc-tcl "$O/xsa/pc_xdc.tcl" > "$O/xsa.out"; then echo "  xsmt_always: SURVIVED"; rc=1
else echo "  xsmt_always: fails as it should ($(grep -c '^FAIL ' "$O/xsa.out") define sets)"; fi
[ $rc = 0 ] && echo "ALL OK" || echo "SOMETHING WRONG"
exit $rc
