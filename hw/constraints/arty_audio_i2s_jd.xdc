## Audio (Sound Blaster 16) with AUDIO_I2S, today's Pmod layout (no EXTBOARD): the Digilent Pmod I2S2 (CS4344 DAC on its
## top row: 1 MCLK, 2 LRCK, 3 SCLK, 4 SDIN, 5 GND, 6 VCC; the CS5343 ADC on the bottom row is not used; its MST / SLV
## jumper on SLV). JA is the SD card's (Pmod MicroSD, arty_sd.xdc), so the DAC sits on JD's spare bottom row: JD7-JD10,
## the Pmod I2S2's top row through a 6-pin cable (JD11 / JD12 = GND / VCC like its pins 5 / 6).
## With EXTBOARD (the VGA + USB + SD extension board takes JD7-10 for SD data): arty_audio_i2s_ja.xdc, the Pmod on JA.
## arty_pc_top.v / i2s_tx.v: MCLK 12.2685 MHz (mmcm_v CLKOUT3, forwarded through an ODDR), SCLK = MCLK / 4,
## LRCK = MCLK / 256 = 47.924 kHz, 24-bit I2S format (docs/AUDIO.md).
set_property -dict { PACKAGE_PIN E2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_mclk]
set_property -dict { PACKAGE_PIN D2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_lrck]
set_property -dict { PACKAGE_PIN H2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_sclk]
set_property -dict { PACKAGE_PIN G2  IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_sdin]
## (the DAC needs only MCLK and LRCK from the same source; their phase, and SCLK / SDIN's, are uncritical: SDIN changes on
##  SCLK's falling edge, 163 ns before the DAC samples it)
set_false_path -to [get_ports {i2s_mclk i2s_lrck i2s_sclk i2s_sdin}]
