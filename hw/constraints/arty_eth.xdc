## Ethernet PHY (TI DP83848J, MII) - NE2000-compatible card (hw/rtl/port/ne2000.v).
## Pins from Digilent's Arty-A7-100-Master.xdc.
set_property -dict { PACKAGE_PIN G18 IOSTANDARD LVCMOS33 } [get_ports eth_ref_clk]
set_property -dict { PACKAGE_PIN C16 IOSTANDARD LVCMOS33 } [get_ports eth_rstn]
set_property -dict { PACKAGE_PIN F16 IOSTANDARD LVCMOS33 } [get_ports eth_mdc]
set_property -dict { PACKAGE_PIN K13 IOSTANDARD LVCMOS33 } [get_ports eth_mdio]
set_property -dict { PACKAGE_PIN H16 IOSTANDARD LVCMOS33 } [get_ports eth_tx_clk]
set_property -dict { PACKAGE_PIN H15 IOSTANDARD LVCMOS33 } [get_ports eth_tx_en]
set_property -dict { PACKAGE_PIN H14 IOSTANDARD LVCMOS33 } [get_ports {eth_txd[0]}]
set_property -dict { PACKAGE_PIN J14 IOSTANDARD LVCMOS33 } [get_ports {eth_txd[1]}]
set_property -dict { PACKAGE_PIN J13 IOSTANDARD LVCMOS33 } [get_ports {eth_txd[2]}]
set_property -dict { PACKAGE_PIN H17 IOSTANDARD LVCMOS33 } [get_ports {eth_txd[3]}]
set_property -dict { PACKAGE_PIN F15 IOSTANDARD LVCMOS33 } [get_ports eth_rx_clk]
set_property -dict { PACKAGE_PIN G16 IOSTANDARD LVCMOS33 } [get_ports eth_rx_dv]
set_property -dict { PACKAGE_PIN C17 IOSTANDARD LVCMOS33 } [get_ports eth_rxerr]
set_property -dict { PACKAGE_PIN D18 IOSTANDARD LVCMOS33 } [get_ports {eth_rxd[0]}]
set_property -dict { PACKAGE_PIN E17 IOSTANDARD LVCMOS33 } [get_ports {eth_rxd[1]}]
set_property -dict { PACKAGE_PIN E18 IOSTANDARD LVCMOS33 } [get_ports {eth_rxd[2]}]
set_property -dict { PACKAGE_PIN G17 IOSTANDARD LVCMOS33 } [get_ports {eth_rxd[3]}]

## MII clocks from the PHY: 25 MHz at 100 Mb/s (2.5 MHz at 10 Mb/s). The card crosses to
## the system clock through async FIFOs.
create_clock -name eth_tx_clk -period 40.000 [get_ports eth_tx_clk]
create_clock -name eth_rx_clk -period 40.000 [get_ports eth_rx_clk]
set_clock_groups -asynchronous -group [get_clocks eth_tx_clk] -group [get_clocks eth_rx_clk] \
    -group [get_clocks -include_generated_clocks sys_clk_pin]
## MII I/O: registered in the PHY clock domains (in the IOBs); the PHY's setup / hold
## windows are far wider than the FPGA's I/O delays at 25 MHz.
set_property IOB TRUE [get_ports {eth_txd[*] eth_tx_en eth_rxd[*] eth_rx_dv eth_rxerr}]
set_false_path -to   [get_ports {eth_txd[*] eth_tx_en eth_ref_clk eth_rstn eth_mdc}]
set_false_path -from [get_ports {eth_rxd[*] eth_rx_dv eth_rxerr}]
