## I2S_XSMT (with AUDIO_I2S + EXTBOARD): a PCM5102A DAC board on JA (JA1-4 MCLK, LRCK, BCK, DIN as the Pmod I2S2) whose
## XSMT (soft mute: low = muted) is pulled down by 10K and wired to JA10. arty_pc_top.v drives it high once the
## I2S clock (mmcm_v) is locked. Not for a Pmod I2S2: its JA10 is the ADC's SDOUT (an output).
set_property -dict { PACKAGE_PIN K16 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports i2s_xsmt]
set_false_path -to [get_ports i2s_xsmt]
