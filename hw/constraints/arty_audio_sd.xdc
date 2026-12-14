## Audio (Sound Blaster 16, hw/rtl/port/sb16.v), the default output (no AUDIO_I2S): sigma-delta bit streams at the
## system clock on the shield header, IO0 = left, IO1 = right. Each needs an RC low-pass to a line input, e.g.
## 1 kOhm + 10 nF (corner ~16 kHz), or two stages for less noise (docs/AUDIO.md).
set_property -dict { PACKAGE_PIN V15 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports audio_l]
set_property -dict { PACKAGE_PIN U16 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW } [get_ports audio_r]
set_false_path -to [get_ports {audio_l audio_r}]
