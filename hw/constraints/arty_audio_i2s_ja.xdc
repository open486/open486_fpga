## Audio (Sound Blaster 16) with AUDIO_I2S on the extension board layout (EXTBOARD): the Digilent Pmod I2S2 plugged
## straight into JA (top row JA1-4 = its MCLK, LRCK, SCLK, SDIN; JA5 / JA6 GND / VCC; the bottom row = its unused ADC,
## left undriven by the FPGA - JA7-10 are not assigned). Its MST / SLV jumper on SLV.
## arty_pc_top.v / i2s_tx.v: MCLK 12.2685 MHz (mmcm_v CLKOUT3, forwarded through an ODDR), SCLK = MCLK / 4,
## LRCK = MCLK / 256 = 47.924 kHz, 24-bit I2S format (docs/AUDIO.md).
set_property -dict { PACKAGE_PIN G13 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_mclk]
set_property -dict { PACKAGE_PIN B11 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_lrck]
set_property -dict { PACKAGE_PIN A11 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_sclk]
set_property -dict { PACKAGE_PIN D12 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_sdin]
## (the DAC needs only MCLK and LRCK from the same source; their phase, and SCLK / SDIN's, are uncritical: SDIN changes on
##  SCLK's falling edge, 163 ns before the DAC samples it)
set_false_path -to [get_ports {i2s_mclk i2s_lrck i2s_sclk i2s_sdin}]
