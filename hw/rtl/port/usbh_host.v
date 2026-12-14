// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// USB HID host for one port: one low-speed keyboard, mouse or gamepad. Our own design (spec:
// core3-work/runs/usbhost_spec.md):
//   usbh_line (wire) -> usbh_xact (packets, transactions) -> usbh_enum (enumeration, polling, LEDs) -> the report
//   decode here. Only error-free reports with the expected DATA0 / DATA1 toggle get here.
// Reports (HID 1.11 boot protocol):
//   keyboard  byte 0 modifiers, bytes 2-5 the first four keys (6+ bytes)
//   mouse     byte 0 buttons, 1 dx, 2 dy (3+ bytes)
//   The keyboard and mouse fields show the receive buffer: valid while report is 1 (take them then; the wrappers
//   do), they change with later packets.
//   gamepad   8-byte reports, the layout of the SNES-style pads this PC has supported so far:
//             byte 0 bits 1-0 = 2: not a pad report (a DualShock 2 adapter's other report): ignored
//             left / right: byte 3 bits 7-6 = 00 / 11, else byte 0 = 00h / FFh; up / down the same from bytes 4 / 1
//             byte 5 bits 4-7: X A B Y; byte 6 bit 4 Select, bit 5 Start, bit 0 L, bit 1 R
// report pulses once per accepted report (any type).
module usbh_host (
    input               usbclk,                 // 12 MHz
    input               usbrst_n,               // synchronous to usbclk
    inout               usb_dm, usb_dp,
    input       [2:0]   kbd_leds,               // { scroll, caps, num } (usbclk domain)

    output      [1:0]   typ,                    // 0 none, 1 keyboard, 2 mouse, 3 gamepad
    output reg          report,
    output              conerr,                 // not usable: full speed, unsupported device, failed requests

    output      [7:0]   key_modifiers,          // valid with report (see above)
    output      [7:0]   key1, key2, key3, key4,
    output      [7:0]   mouse_btn,
    output signed [7:0] mouse_dx, mouse_dy,
    output reg          game_l, game_r, game_u, game_d,
    output reg          game_a, game_b, game_x, game_y, game_sel, game_sta,
    output reg          game_lb, game_rb,

    output      [13:0]  dbg_pc,                 // { state, last result, transmission errors } (usbh_enum)
    output              dbg_connected
);

wire rst = !usbrst_n;

wire       dp_o, dm_o, oe;
assign usb_dp = oe ? dp_o : 1'bz;
assign usb_dm = oe ? dm_o : 1'bz;

wire       tx_go, tx_end, tx_take, tx_busy, eop_go, reset_drv;
wire [7:0] tx_data;
wire       rx_active, rx_byte, rx_eop, rx_err, rx_crc_ok, tx_crc;
wire [7:0] rx_data;
wire [1:0] line;
usbh_line #(.FS(0), .CPB(8)) uline (
    .clk(usbclk), .rst(rst), .dp_i(usb_dp), .dm_i(usb_dm), .dp_o(dp_o), .dm_o(dm_o), .oe(oe),
    .tx_go(tx_go), .tx_data(tx_data), .tx_end(tx_end), .tx_crc(tx_crc), .tx_take(tx_take), .tx_busy(tx_busy),
    .eop_go(eop_go), .reset_drv(reset_drv),
    .rx_active(rx_active), .rx_byte(rx_byte), .rx_data(rx_data), .rx_eop(rx_eop), .rx_err(rx_err), .rx_crc_ok(rx_crc_ok), .line(line));

wire        x_go, x_tog, x_done, x_rtog, x_busy;
wire [1:0]  x_kind;
wire [6:0]  x_addr;
wire [3:0]  x_endp, x_olen, x_rlen;
wire [2:0]  x_oidx, x_res;
wire [7:0]  x_obyte;
wire [63:0] x_rbuf;
usbh_xact #(.CPB(8)) uxact (
    .clk(usbclk), .rst(rst), .go(x_go), .kind(x_kind), .addr(x_addr), .endp(x_endp), .tog(x_tog), .olen(x_olen),
    .oidx(x_oidx), .obyte(x_obyte), .done(x_done), .res(x_res), .rbuf(x_rbuf), .rlen(x_rlen), .rtog(x_rtog),
    .busy(x_busy), .tx_go(tx_go), .tx_data(tx_data), .tx_end(tx_end), .tx_crc(tx_crc), .tx_take(tx_take), .tx_busy(tx_busy),
    .rx_active(rx_active), .rx_byte(rx_byte), .rx_data(rx_data), .rx_eop(rx_eop), .rx_err(rx_err), .rx_crc_ok(rx_crc_ok));

wire rep;
usbh_enum #(.CLK_MS(12000)) uenum (
    .clk(usbclk), .rst(rst), .line(line), .oe(oe), .line_busy(tx_busy), .eop_go(eop_go), .reset_drv(reset_drv),
    .leds(kbd_leds),
    .x_go(x_go), .x_kind(x_kind), .x_addr(x_addr), .x_endp(x_endp), .x_tog(x_tog), .x_olen(x_olen),
    .x_oidx(x_oidx), .x_obyte(x_obyte), .x_done(x_done), .x_res(x_res), .x_rbuf(x_rbuf), .x_rlen(x_rlen),
    .x_rtog(x_rtog), .x_busy(x_busy),
    .typ(typ), .rep(rep), .attached(dbg_connected), .err(conerr), .diag(dbg_pc));

// ---------------------------------------------------------------- report decode
wire [7:0] b0 = x_rbuf[7:0],   b1 = x_rbuf[15:8],  b2 = x_rbuf[23:16], b3 = x_rbuf[31:24];
wire [7:0] b4 = x_rbuf[39:32], b5 = x_rbuf[47:40], b6 = x_rbuf[55:48];
assign key_modifiers = b0;
assign key1 = b2; assign key2 = b3; assign key3 = b4; assign key4 = b5;
assign mouse_btn = b0; assign mouse_dx = b1; assign mouse_dy = b2;

always @(posedge usbclk) begin
    report <= rep && (typ == 2'd1 ? x_rlen >= 4'd6 : typ == 2'd2 ? x_rlen >= 4'd3 : typ == 2'd3);
    if (rst) begin
        { game_l, game_r, game_u, game_d, game_a, game_b, game_x, game_y, game_sel, game_sta, game_lb, game_rb } <= 12'd0;
    end else if (rep && typ == 2'd3 && x_rlen == 4'd8 && b0[1:0] != 2'b10) begin
        game_l <= b3[7:6] == 2'b00 || (b3[7:6] != 2'b11 && b0 == 8'h00);
        game_r <= b3[7:6] == 2'b11 || (b3[7:6] != 2'b00 && b0 == 8'hFF);
        game_u <= b4[7:6] == 2'b00 || (b4[7:6] != 2'b11 && b1 == 8'h00);
        game_d <= b4[7:6] == 2'b11 || (b4[7:6] != 2'b00 && b1 == 8'hFF);
        game_x <= b5[4]; game_a <= b5[5]; game_b <= b5[6]; game_y <= b5[7];
        game_sel <= b6[4]; game_sta <= b6[5]; game_lb <= b6[0]; game_rb <= b6[1];
    end
end

endmodule
