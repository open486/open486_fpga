## EXTBOARD: the VGA + USB + SD extension board (pmods/PMOD VGA_WITH_USB_AND_SD, KiCad; PCB 21 Nov 2026 = gerbers v1)
## on JB + JC + JD, in place of arty_vga.xdc (Pmod VGA on JB + JC) and arty_sd.xdc (Pmod MicroSD on JA). USB stays in
## arty_usb.xdc (JD1-4, the same pins on both layouts). Pmod pin numbering (5 / 11 GND, 6 / 12 3.3 V); checked against the
## board's netlist (schematic and PCB agree): through two 74ALVC245 buffers, the 330 / 160 ohm R-2R ladders (bit 3 nearest
## the connector) reach DE-15 pins 1 (red), 2 (green), 3 (blue); HS / VS through 100 ohm to pins 13 / 14.
##
##   JB: 1-4 R0..R3                 7-10 B0..B3       (today's Pmod VGA: G0..G3 on JB7-10)
##   JC: 1-4 G0..G3   7 HS   8 VS   9 SD CLK   10 SD CMD   (today: B0..B3 on JC1-4, JC9 / 10 unused)
##   JD: 1-4 USB (unchanged)        7-10 SD DAT0..DAT3
## The microSD socket's card-detect pin is not connected (the design never used one: no sd_cd_n port).
## JA is free: the Pmod I2S2 with AUDIO_I2S (arty_audio_i2s_ja.xdc).

## ---------------------------------------------------------------- VGA
set_property -dict { PACKAGE_PIN E15 IOSTANDARD LVCMOS33 } [get_ports {vga_r[0]}]
set_property -dict { PACKAGE_PIN E16 IOSTANDARD LVCMOS33 } [get_ports {vga_r[1]}]
set_property -dict { PACKAGE_PIN D15 IOSTANDARD LVCMOS33 } [get_ports {vga_r[2]}]
set_property -dict { PACKAGE_PIN C15 IOSTANDARD LVCMOS33 } [get_ports {vga_r[3]}]
set_property -dict { PACKAGE_PIN J17 IOSTANDARD LVCMOS33 } [get_ports {vga_b[0]}]
set_property -dict { PACKAGE_PIN J18 IOSTANDARD LVCMOS33 } [get_ports {vga_b[1]}]
set_property -dict { PACKAGE_PIN K15 IOSTANDARD LVCMOS33 } [get_ports {vga_b[2]}]
set_property -dict { PACKAGE_PIN J15 IOSTANDARD LVCMOS33 } [get_ports {vga_b[3]}]
set_property -dict { PACKAGE_PIN U12 IOSTANDARD LVCMOS33 } [get_ports {vga_g[0]}]
set_property -dict { PACKAGE_PIN V12 IOSTANDARD LVCMOS33 } [get_ports {vga_g[1]}]
set_property -dict { PACKAGE_PIN V10 IOSTANDARD LVCMOS33 } [get_ports {vga_g[2]}]
set_property -dict { PACKAGE_PIN V11 IOSTANDARD LVCMOS33 } [get_ports {vga_g[3]}]
set_property -dict { PACKAGE_PIN U14 IOSTANDARD LVCMOS33 } [get_ports vga_hs]
set_property -dict { PACKAGE_PIN V14 IOSTANDARD LVCMOS33 } [get_ports vga_vs]

## ---------------------------------------------------------------- SD card (4-bit SD bus)
## The board has 10k pull-ups on CMD and DAT0-3 (and 33 ohm in series with CLK); the FPGA's weak pull-ups stay as on JA.
set_property -dict { PACKAGE_PIN T13 IOSTANDARD LVCMOS33 } [get_ports sd_clk]
set_property -dict { PACKAGE_PIN U13 IOSTANDARD LVCMOS33 PULLUP true } [get_ports sd_cmd]
set_property -dict { PACKAGE_PIN E2  IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[0]}]
set_property -dict { PACKAGE_PIN D2  IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[1]}]
set_property -dict { PACKAGE_PIN H2  IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[2]}]
set_property -dict { PACKAGE_PIN G2  IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[3]}]
## (the SD timing limits as in arty_sd.xdc: 10 ns out, 8 ns in)
set_max_delay -datapath_only 10.0 -from [all_clocks] -to [get_ports {sd_clk sd_cmd sd_dat[*]}]
set_max_delay -datapath_only  8.0 -from [get_ports {sd_cmd sd_dat[*]}] -to [all_clocks]
