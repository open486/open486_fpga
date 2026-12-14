## Arty A7-100T Pmod pins for the full PC (see arty_base.xdc for allocation notes).

## ---------------------------------------------------------------- JA: Pmod MicroSD
## Digilent Pmod MicroSD: 1 DAT3/CS, 2 CMD/MOSI, 3 DAT0/MISO, 4 CLK, 7 DAT1, 8 DAT2, 9 CD
set_property -dict { PACKAGE_PIN G13 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {sd_dat[3]}]
set_property -dict { PACKAGE_PIN B11 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports sd_cmd]
set_property -dict { PACKAGE_PIN A11 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {sd_dat[0]}]
set_property -dict { PACKAGE_PIN D12 IOSTANDARD LVCMOS33 SLEW FAST  } [get_ports sd_clk]
set_property -dict { PACKAGE_PIN D13 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {sd_dat[1]}]
set_property -dict { PACKAGE_PIN B18 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports {sd_dat[2]}]
set_property -dict { PACKAGE_PIN A18 IOSTANDARD LVCMOS33 PULLUP TRUE } [get_ports sd_cd_n]

## ---------------------------------------------------------------- JD: USB host (low-speed)
## Each port: D+ and D- each with a 15k pull-down to GND on the Pmod, 5V VBUS via polyfuse.
## JD1/JD2 = USB port 1, JD3/JD4 = USB port 2 (a keyboard, mouse or pad on either). JD7..JD10: the I2S DAC with AUDIO_I2S (arty_audio_i2s_jd.xdc).
set_property -dict { PACKAGE_PIN D4  IOSTANDARD LVCMOS33 } [get_ports usb0_dp]
set_property -dict { PACKAGE_PIN D3  IOSTANDARD LVCMOS33 } [get_ports usb0_dm]
set_property -dict { PACKAGE_PIN F4  IOSTANDARD LVCMOS33 } [get_ports usb1_dp]
set_property -dict { PACKAGE_PIN F3  IOSTANDARD LVCMOS33 } [get_ports usb1_dm]
