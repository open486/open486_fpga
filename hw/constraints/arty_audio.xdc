## Audio status LEDs (Sound Blaster 16, hw/rtl/port/sb16.v), whichever audio output is built. The output pins are in
## arty_audio_sd.xdc (sigma-delta on the shield header, the default) or arty_audio_i2s_jd.xdc / _ja.xdc (AUDIO_I2S: an I2S DAC on
## a Pmod); build_pc.tcl reads one of them.
## RGB LED LD0: green = Sound Blaster transfer active, blue = audio signal present
set_property -dict { PACKAGE_PIN F6 IOSTANDARD LVCMOS33 } [get_ports led0_g]
set_property -dict { PACKAGE_PIN E1 IOSTANDARD LVCMOS33 } [get_ports led0_b]
set_false_path -to [get_ports {led0_g led0_b}]
