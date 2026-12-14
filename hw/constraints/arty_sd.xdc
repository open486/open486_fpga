## SD card on Pmod JA, 4-bit SD bus (Digilent Pmod MicroSD pinout).
##   JA1 DAT3/CS   JA2 CMD/MOSI   JA3 DAT0/MISO   JA4 CLK   JA7 DAT1   JA8 DAT2
## CMD and DAT are open/bidirectional and need pull-ups; the card module has 10k ones,
## the FPGA's weak pull-ups are added for a module without them.
set_property -dict { PACKAGE_PIN G13 IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[3]}]
set_property -dict { PACKAGE_PIN B11 IOSTANDARD LVCMOS33 PULLUP true } [get_ports sd_cmd]
set_property -dict { PACKAGE_PIN A11 IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[0]}]
set_property -dict { PACKAGE_PIN D12 IOSTANDARD LVCMOS33 } [get_ports sd_clk]
set_property -dict { PACKAGE_PIN D13 IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[1]}]
set_property -dict { PACKAGE_PIN B18 IOSTANDARD LVCMOS33 PULLUP true } [get_ports {sd_dat[2]}]

## Up to 25 MHz (2 system clocks per SD clock): outputs change on the SD clock's falling edge, 20 ns before the card
## samples them (5 ns setup, 5 ns hold); inputs are sampled a whole SD clock (40 ns) after the edge the card drives
## them on (14 ns card delay). No phase relationship at the pins, but the clock / data skew and the way out / in are
## bounded: 10 ns out (so <= 10 ns skew), 8 ns in.
set_max_delay -datapath_only 10.0 -from [all_clocks] -to [get_ports {sd_clk sd_cmd sd_dat[*]}]
set_max_delay -datapath_only  8.0 -from [get_ports {sd_cmd sd_dat[*]}] -to [all_clocks]
