## USB port 1 (low speed, usbh_host) on Pmod JD; a keyboard, mouse or gamepad on either port (usb_ports).
##   JD1 = D+   JD2 = D-   (plus GND from JD5, VBUS from the Arty's 5V pin)
## External 15k pull-downs on D+ and D- (to JD GND) are REQUIRED: with only the FPGA's
## weak internal pull-downs below, the keyboard did not enumerate (LD4 stayed off).
set_property -dict { PACKAGE_PIN D4 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports usb_dp]
set_property -dict { PACKAGE_PIN D3 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports usb_dm]

## USB port 2 on the same Pmod: JD3 = D+, JD4 = D- (15k pull-downs required here too).
set_property -dict { PACKAGE_PIN F4 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports usb2_dp]
set_property -dict { PACKAGE_PIN F3 IOSTANDARD LVCMOS33 PULLDOWN true } [get_ports usb2_dm]

## 1.5 Mbit/s, sampled/driven by clk_usb logic 8 clocks per bit: no I/O timing to constrain.
set_false_path -to   [get_ports {usb_dp usb_dm usb2_dp usb2_dm}]
set_false_path -from [get_ports {usb_dp usb_dm usb2_dp usb2_dm}]
