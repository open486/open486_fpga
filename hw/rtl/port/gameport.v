// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// PC game port (I/O 201h) fed by a USB gamepad on the mouse's USB port (usb_mouse: usbh_host reports a
// gamepad as device type 3 - d-pad as left / right / up / down, buttons A B X Y Select Start).
//
// The classic interface: a write to 201h (any value) fires four one-shots; a read returns
//   bits 0-3: joystick A X, A Y, B X, B Y - 1 while that axis' one-shot runs (the time is the pot's position)
//   bits 4-7: joystick A button 1, 2, B button 1, 2 (or a 4-button stick's buttons 1-4) - 0 = pressed
// The d-pad gives three positions per axis, the standard 0 / 50 / 100 kOhm times (24.2 us + 11 ns per Ohm):
// 24 us (left / up), 574 us (centred), 1124 us (right / down). Joystick B, and joystick A while no gamepad
// is plugged in, are "not connected": like an open pot, their bits stay 1 after a write - how DOS games and
// Windows 95's gameport joystick driver tell that a stick is absent. Buttons: A, B, X, Y -> buttons 1-4.
// In the pad's keyboard mode (usb_keyboard: Select + Start) the port shows no joystick.
module gameport #(
    parameter integer CLK_HZ = 50_000_000
) (
    input               clk,
    input               rst_n,
    input       [15:0]  io_address,             // dword-aligned: 201h = address 200h, byte lane 1
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    output              sel,
    output reg          io_readdatavalid,
    output reg  [31:0]  io_readdata,

    // from usb_mouse (usbclk domain, levels that change at most once per report)
    input       [1:0]   dev_type,               // 3: a gamepad is plugged in
    input               pad_l, pad_r, pad_u, pad_d,
    input               pad_a, pad_b, pad_x, pad_y,
    input               kbmode,                 // clk domain (usb_keyboard): the pad is in keyboard mode - no joystick
    // diagnostics at 204h-207h (usbclk domain, sampled): 204h port 2 device losses; 205h { 2'b0, connected,
    // conerr, port 2 type[1:0], port 1 type[1:0] } (port 2 = JD3/4); 206h / 207h port 2's host diagnostics (usbh_enum diag)
    input       [7:0]   dbg_wd,
    input       [1:0]   dbg_type_kbd, dbg_type_mouse,
    input               dbg_conerr, dbg_conn,
    input       [13:0]  dbg_pc
);

wire   sel_gp  = io_address == 16'h0200 && io_byteenable[1];
wire   sel_dbg = io_address == 16'h0204;
assign sel = sel_gp || sel_dbg;
reg [31:0] dg1, dg2;
always @(posedge clk) begin
    dg1 <= { 2'b00, dbg_pc, 2'b00, dbg_conn, dbg_conerr, dbg_type_mouse, dbg_type_kbd, dbg_wd };
    dg2 <= dg1;
end

// ---------------------------------------------------------------- the pad's state into clk (per-bit synchronizers)
reg [9:0] s1, s2;
always @(posedge clk) begin
    s1 <= { dev_type == 2'd3, pad_l, pad_r, pad_u, pad_d, pad_a, pad_b, pad_x, pad_y, 1'b0 };
    s2 <= s1;
end
wire present = s2[9] && !kbmode;
wire l = s2[8], r = s2[7], u = s2[6], d = s2[5];
wire [3:0] btn = { s2[1], s2[2], s2[3], s2[4] };       // { Y, X, B, A }: buttons 4..1

localparam integer T_MIN = CLK_HZ / 1_000_000 * 24;    // 24 us
localparam integer T_MID = CLK_HZ / 1_000_000 * 574;   // 574 us
localparam integer T_MAX = CLK_HZ / 1_000_000 * 1124;  // 1124 us

function [16:0] tsel(input lo, input hi);
    tsel = lo ? T_MIN[16:0] : hi ? T_MAX[16:0] : T_MID[16:0];
endfunction

reg [16:0] tx, ty;                                     // joystick A's one-shots (cycles left)
reg [3:0]  axis;                                       // the four one-shot outputs
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        tx <= 17'd0; ty <= 17'd0; axis <= 4'b0000; io_readdatavalid <= 1'b0; io_readdata <= 32'hFFFF_FFFF;
    end else begin
        io_readdatavalid <= 1'b0;
        if (io_write && sel_gp) begin
            axis <= 4'b1111;
            tx <= tsel(l, r); ty <= tsel(u, d);
        end else begin
            if (tx != 17'd0) tx <= tx - 17'd1; else if (present) axis[0] <= 1'b0;
            if (ty != 17'd0) ty <= ty - 17'd1; else if (present) axis[1] <= 1'b0;
        end
        if (io_read && sel_gp) begin
            io_readdatavalid <= 1'b1;
            io_readdata <= { 16'hFFFF, present ? ~btn : 4'hF, axis, 8'hFF };
        end
        if (io_read && sel_dbg) begin
            io_readdatavalid <= 1'b1;
            io_readdata <= dg2;
        end
    end
end

endmodule
