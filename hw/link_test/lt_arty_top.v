// PCI link test on the Arty A7-100T: clocks and I/O cells around lt_arty_core.v (docs/LINK_TEST.md).
// Both MMCMs run at VCO = link clock x DIV; one phase step is 1/56 of a VCO period, so a link clock period is 56 x DIV steps.
module lt_arty_top #(
    parameter KHZ  = 50000,
    parameter MULT = 10,                        // 100 MHz x MULT = the VCO (600-1200 MHz)
    parameter DIV  = 20
)(
    input           clk100,
    input           uart_rx_i,
    output          uart_tx_o,
    output [3:0]    led,                        // 0 / 1 MMCM locked (down / up), 2 sideband active
    output          dn_clk,
    output [17:0]   dn,
    input           up_clk,
    input  [9:0]    up,
    output          sb_clk, sb_en, sb_mosi,
    input           sb_miso
);
localparam real UP_NS = 1.0e6 / KHZ;

wire clk;
BUFG b0 (.I(clk100), .O(clk));

wire rst_up, ps_en_dn, ps_en_up, ps_inc, ps_done_dn, ps_done_up, lock_dn, lock_up;

// down: CLKOUT0 the data, CLKOUT1 the forwarded clock (phase swept)
wire fb_a, c0, c1, tx_clk, fw_clk;
MMCME2_ADV #(.CLKIN1_PERIOD(10.0), .CLKFBOUT_MULT_F(MULT), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(DIV), .CLKOUT1_DIVIDE(DIV),
    .CLKOUT1_USE_FINE_PS("TRUE")) mm_dn (
    .CLKIN1(clk), .CLKIN2(1'b0), .CLKINSEL(1'b1), .CLKFBIN(fb_a), .CLKFBOUT(fb_a), .CLKFBOUTB(),
    .CLKOUT0(c0), .CLKOUT0B(), .CLKOUT1(c1), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
    .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKINSTOPPED(), .CLKFBSTOPPED(), .LOCKED(lock_dn), .PWRDWN(1'b0), .RST(1'b0),
    .PSCLK(clk), .PSEN(ps_en_dn), .PSINCDEC(ps_inc), .PSDONE(ps_done_dn),
    .DADDR(7'd0), .DCLK(1'b0), .DEN(1'b0), .DI(16'd0), .DWE(1'b0), .DO(), .DRDY());
BUFG b1 (.I(c0), .O(tx_clk));
BUFG b2 (.I(c1), .O(fw_clk));

// up: the capture clock from the bridge's clock (phase swept)
wire up_i, fb_b, fb_bg, c2, up_ck;
IBUF ib (.I(up_clk), .O(up_i));
MMCME2_ADV #(.CLKIN1_PERIOD(UP_NS), .CLKFBOUT_MULT_F(DIV), .DIVCLK_DIVIDE(1), .CLKOUT0_DIVIDE_F(DIV),
    .CLKOUT0_USE_FINE_PS("TRUE")) mm_up (
    .CLKIN1(up_i), .CLKIN2(1'b0), .CLKINSEL(1'b1), .CLKFBIN(fb_bg), .CLKFBOUT(fb_b), .CLKFBOUTB(),
    .CLKOUT0(c2), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(), .CLKOUT3(), .CLKOUT3B(),
    .CLKOUT4(), .CLKOUT5(), .CLKOUT6(), .CLKINSTOPPED(), .CLKFBSTOPPED(), .LOCKED(lock_up), .PWRDWN(1'b0), .RST(rst_up),
    .PSCLK(clk), .PSEN(ps_en_up), .PSINCDEC(ps_inc), .PSDONE(ps_done_up),
    .DADDR(7'd0), .DCLK(1'b0), .DEN(1'b0), .DI(16'd0), .DWE(1'b0), .DO(), .DRDY());
BUFG b3 (.I(fb_b), .O(fb_bg));
BUFG b4 (.I(c2), .O(up_ck));

wire [17:0] dn_w;
lt_arty_core #(.KHZ(KHZ), .STEPS(56 * DIV)) core (
    .clk(clk), .rx(uart_rx_i), .tx(uart_tx_o), .tx_clk(tx_clk), .dn(dn_w), .up_ck(up_ck), .up(up),
    .lock_dn(lock_dn), .lock_up(lock_up), .rst_up(rst_up),
    .ps_en_dn(ps_en_dn), .ps_en_up(ps_en_up), .ps_inc(ps_inc), .ps_done_dn(ps_done_dn), .ps_done_up(ps_done_up),
    .sb_clk(sb_clk), .sb_en(sb_en), .sb_mosi(sb_mosi), .sb_miso(sb_miso));

// data and clock leave through ODDRs alike, so they start aligned; the clock inverted: it rises in the middle of the bit
genvar i;
generate for (i = 0; i < 18; i = i + 1) begin : o
    ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) od (.C(tx_clk), .CE(1'b1), .D1(dn_w[i]), .D2(dn_w[i]), .R(1'b0), .S(1'b0), .Q(dn[i]));
end endgenerate
ODDR #(.DDR_CLK_EDGE("SAME_EDGE")) oc (.C(fw_clk), .CE(1'b1), .D1(1'b0), .D2(1'b1), .R(1'b0), .S(1'b0), .Q(dn_clk));

assign led = { 1'b0, sb_en, lock_up, lock_dn };
endmodule
