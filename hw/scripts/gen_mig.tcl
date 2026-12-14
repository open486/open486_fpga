# Generate and synthesize (out of context) the MIG 7-series DDR3 controller.
#
#   source hw/scripts/gen_mig.tcl      (from build_pc.tcl; needs $root, $out, $part)
#
# The configuration is hw/ip/mig_ddr3.prj: Arty A7-100T DDR3L (MT41K128M16XX-15E),
# 16-bit, 325 MHz (650 MT/s), 4:1 -> ui_clk 81.25 MHz, sys_clk_i and clk_ref_i both
# 200 MHz with no input buffer, active-low sys_rst. Taken from the user's working
# Arty video card design (only the module name changed).
#
# The IP lives in $out/ip and is only regenerated when it does not exist yet.

set ipdir $out/ip
set xci   $ipdir/mig_ddr3/mig_ddr3.xci

if {![file exists $xci]} {
    file mkdir $ipdir
    create_ip -name mig_7series -vendor xilinx.com -library ip -module_name mig_ddr3 -dir $ipdir
    file copy -force $root/hw/ip/mig_ddr3.prj $ipdir/mig_ddr3/mig_ddr3.prj
    set_property -dict [list CONFIG.XML_INPUT_FILE {mig_ddr3.prj}] [get_ips mig_ddr3]
    generate_target {instantiation_template synthesis} [get_ips mig_ddr3]
} else {
    read_ip $xci
}
synth_ip [get_ips mig_ddr3]
