## PCI link test (docs/LINK_TEST.md): Arty A7-100T pins, from Digilent's Arty-A7-100-Master.xdc. IO0 is free.
set_property -dict { PACKAGE_PIN E3  IOSTANDARD LVCMOS33 } [get_ports clk100]
create_clock -name clk100 -period 10.000 [get_ports clk100]
set_property -dict { PACKAGE_PIN D10 IOSTANDARD LVCMOS33 } [get_ports uart_tx_o]
set_property -dict { PACKAGE_PIN A9  IOSTANDARD LVCMOS33 } [get_ports uart_rx_i]
set_property -dict { PACKAGE_PIN H5  IOSTANDARD LVCMOS33 } [get_ports {led[0]}]
set_property -dict { PACKAGE_PIN J5  IOSTANDARD LVCMOS33 } [get_ports {led[1]}]
set_property -dict { PACKAGE_PIN T9  IOSTANDARD LVCMOS33 } [get_ports {led[2]}]
set_property -dict { PACKAGE_PIN T10 IOSTANDARD LVCMOS33 } [get_ports {led[3]}]

## the link (inputs pulled down: an open wire reads 0)
set_property -dict { PACKAGE_PIN U11 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[0]}]   ;# IO26
set_property -dict { PACKAGE_PIN V16 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[1]}]   ;# IO27
set_property -dict { PACKAGE_PIN M13 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[2]}]   ;# IO28
set_property -dict { PACKAGE_PIN R10 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[3]}]   ;# IO29
set_property -dict { PACKAGE_PIN R11 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[4]}]   ;# IO30
set_property -dict { PACKAGE_PIN R13 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[5]}]   ;# IO31
set_property -dict { PACKAGE_PIN R15 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[6]}]   ;# IO32
set_property -dict { PACKAGE_PIN P15 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[7]}]   ;# IO33
set_property -dict { PACKAGE_PIN R16 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[8]}]   ;# IO34
set_property -dict { PACKAGE_PIN N16 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[9]}]   ;# IO35
set_property -dict { PACKAGE_PIN N14 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[10]}]   ;# IO36
set_property -dict { PACKAGE_PIN U17 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[11]}]   ;# IO37
set_property -dict { PACKAGE_PIN T18 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[12]}]   ;# IO38
set_property -dict { PACKAGE_PIN R18 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[13]}]   ;# IO39
set_property -dict { PACKAGE_PIN P18 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[14]}]   ;# IO40
set_property -dict { PACKAGE_PIN N17 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[15]}]   ;# IO41
set_property -dict { PACKAGE_PIN U16 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[16]}]   ;# IO1
set_property -dict { PACKAGE_PIN P14 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn[17]}]   ;# IO2
set_property -dict { PACKAGE_PIN T11 IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {dn_clk}]   ;# IO3
set_property -dict { PACKAGE_PIN R12 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[0]}]   ;# IO4
set_property -dict { PACKAGE_PIN T14 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[1]}]   ;# IO5
set_property -dict { PACKAGE_PIN T15 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[2]}]   ;# IO6
set_property -dict { PACKAGE_PIN T16 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[3]}]   ;# IO7
set_property -dict { PACKAGE_PIN N15 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[4]}]   ;# IO8
set_property -dict { PACKAGE_PIN M16 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[5]}]   ;# IO9
set_property -dict { PACKAGE_PIN V17 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[6]}]   ;# IO10
set_property -dict { PACKAGE_PIN U18 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[7]}]   ;# IO11
set_property -dict { PACKAGE_PIN R17 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[8]}]   ;# IO12
set_property -dict { PACKAGE_PIN M17 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up[9]}]   ;# IOA
set_property -dict { PACKAGE_PIN P17 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {up_clk}]   ;# IO13
set_property -dict { PACKAGE_PIN F1  IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {sb_clk}]   ;# SCK
set_property -dict { PACKAGE_PIN C1  IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {sb_en}]   ;# SS
set_property -dict { PACKAGE_PIN H1  IOSTANDARD LVCMOS33 DRIVE 12 SLEW FAST } [get_ports {sb_mosi}]   ;# MOSI
set_property -dict { PACKAGE_PIN G1  IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports {sb_miso}]   ;# MISO

## The up clock (create_clock: build.tcl, with the frequency). The pins' timing is what the test measures, and the clock
## domains meet only in synchronizers and frozen counters.
set_false_path -to   [get_ports {dn[*] dn_clk uart_tx_o led[*] sb_clk sb_en sb_mosi}]
set_false_path -from [get_ports {up[*] uart_rx_i sb_miso}]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property CFGBVS VCCO [current_design]
