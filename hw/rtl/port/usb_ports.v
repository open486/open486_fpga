// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The two USB ports: one usbh_host each, and a router that makes the ports interchangeable. A keyboard, a mouse
// or a gamepad works on either port:
//   - keyboard reports go to usb_keyboard from the port that holds a keyboard, mouse reports to usb_mouse from
//     the port that holds a mouse. Two keyboards (or two mice): the first one recognised owns the translator
//     until it is unplugged; the other one is ignored.
//   - an owner that goes away leaves the translator without a device for one usbclk (k_on / m_on low), so
//     usb_keyboard / usb_mouse release held keys / buttons before another device's reports arrive.
//   - the keyboard LEDs go to both hosts; usbh_enum sends them only to a keyboard.
//   - gamepad bits are the OR of both ports (gameport.v, usb_keyboard's pad keys).
// Everything here runs on usbclk.
module usb_ports (
    input               usbclk,         // 12 MHz
    input               usbrst_n,       // synchronous to usbclk
    inout               usb1_dp, usb1_dm,
    inout               usb2_dp, usb2_dm,
    input       [2:0]   leds,           // any clock domain (synchronised here): the 8042's LED command {caps, num, scroll}

    output      [1:0]   typ1, typ2,     // per port: 0 none, 1 keyboard, 2 mouse, 3 gamepad
    output              conerr1, conerr2,

    output              k_rep,          // a keyboard report: the k_* fields are valid while it is 1
    output reg          k_on,           // a keyboard is attached (on either port)
    output      [7:0]   k_mod, k_1, k_2, k_3, k_4,

    output              m_rep,          // a mouse report: the m_* fields are valid while it is 1
    output reg          m_on,
    output      [7:0]   m_btn, m_dx, m_dy,

    // gamepad on either port: { left, right, up, down, A, B, X Y, L, R, Select, Start }, 0 while none
    output      [11:0]  pad,

    // port 2 diagnostics (gameport.v shows them at I/O 204h-207h)
    output reg  [7:0]   dbg_wd,         // times a recognised device was lost (wraps)
    output      [13:0]  dbg_diag,       // usbh_enum diag: { state, last result, transmission errors }
    output              dbg_conn
);

// LEDs to the USB domain, in HID order {scroll, caps, num}. A change can be seen with its
// bits skewed for one usbclk; the host then just sends the settled value again.
reg [2:0] led_s1, led_s2;
always @(posedge usbclk) begin
    led_s1 <= { leds[0], leds[2], leds[1] };
    led_s2 <= led_s1;
end

wire        rep1, rep2;
wire [7:0]  mod1, a1, b1, c1, d1, mb1, mx1, my1;
wire [7:0]  mod2, a2, b2, c2, d2, mb2, mx2, my2;
wire [11:0] g1, g2;

usbh_host h1 (
    .usbclk(usbclk), .usbrst_n(usbrst_n),
    .usb_dm(usb1_dm), .usb_dp(usb1_dp), .kbd_leds(led_s2),
    .typ(typ1), .report(rep1), .conerr(conerr1),
    .key_modifiers(mod1), .key1(a1), .key2(b1), .key3(c1), .key4(d1),
    .mouse_btn(mb1), .mouse_dx(mx1), .mouse_dy(my1),
    .game_l(g1[11]), .game_r(g1[10]), .game_u(g1[9]), .game_d(g1[8]),
    .game_a(g1[7]), .game_b(g1[6]), .game_x(g1[5]), .game_y(g1[4]),
    .game_lb(g1[3]), .game_rb(g1[2]), .game_sel(g1[1]), .game_sta(g1[0]),
    .dbg_pc(), .dbg_connected()
);

usbh_host h2 (
    .usbclk(usbclk), .usbrst_n(usbrst_n),
    .usb_dm(usb2_dm), .usb_dp(usb2_dp), .kbd_leds(led_s2),
    .typ(typ2), .report(rep2), .conerr(conerr2),
    .key_modifiers(mod2), .key1(a2), .key2(b2), .key3(c2), .key4(d2),
    .mouse_btn(mb2), .mouse_dx(mx2), .mouse_dy(my2),
    .game_l(g2[11]), .game_r(g2[10]), .game_u(g2[9]), .game_d(g2[8]),
    .game_a(g2[7]), .game_b(g2[6]), .game_x(g2[5]), .game_y(g2[4]),
    .game_lb(g2[3]), .game_rb(g2[2]), .game_sel(g2[1]), .game_sta(g2[0]),
    .dbg_pc(dbg_diag), .dbg_connected(dbg_conn)
);

assign pad = (typ1 == 2'd3 ? g1 : 12'd0) | (typ2 == 2'd3 ? g2 : 12'd0);

// ---------------------------------------------------------------- owners
reg k2, m2;                             // the owner is port 2 (else port 1), valid while k_on / m_on
wire k_lost = k2 ? typ2 != 2'd1 : typ1 != 2'd1;
wire m_lost = m2 ? typ2 != 2'd2 : typ1 != 2'd2;
always @(posedge usbclk) begin
    if (!usbrst_n) begin
        k_on <= 1'b0; k2 <= 1'b0; m_on <= 1'b0; m2 <= 1'b0;
    end else begin
        if (k_on) begin if (k_lost) k_on <= 1'b0; end
        else if (typ1 == 2'd1 || typ2 == 2'd1) begin k_on <= 1'b1; k2 <= typ1 != 2'd1; end
        if (m_on) begin if (m_lost) m_on <= 1'b0; end
        else if (typ1 == 2'd2 || typ2 == 2'd2) begin m_on <= 1'b1; m2 <= typ1 != 2'd2; end
    end
end

assign k_rep = k_on && !k_lost && (k2 ? rep2 : rep1);
assign k_mod = k2 ? mod2 : mod1;
assign k_1   = k2 ? a2 : a1;
assign k_2   = k2 ? b2 : b1;
assign k_3   = k2 ? c2 : c1;
assign k_4   = k2 ? d2 : d1;

assign m_rep = m_on && !m_lost && (m2 ? rep2 : rep1);
assign m_btn = m2 ? mb2 : mb1;
assign m_dx  = m2 ? mx2 : mx1;
assign m_dy  = m2 ? my2 : my1;

// ---------------------------------------------------------------- port 2 diagnostics
reg [1:0] typ2_q;
always @(posedge usbclk) begin
    typ2_q <= typ2;
    if (!usbrst_n) dbg_wd <= 8'd0;
    else if (typ2_q != 2'd0 && typ2 == 2'd0) dbg_wd <= dbg_wd + 8'd1;
end

endmodule
