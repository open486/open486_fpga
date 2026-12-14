// Unit test for usb_ports' router (the two USB ports are interchangeable). The hosts' outputs (device type,
// report strobe, report fields) are forced, nothing is on the wires. Checks:
//   - keyboard on port 2 + mouse on port 1: keyboard reports (fields from port 2) reach k_*, mouse reports
//     (fields from port 1) reach m_*, and neither shows up on the other side
//   - two keyboards: the first one recognised owns k_*; the second one's reports are dropped; when the owner
//     goes, k_on is low for at least one clock before the second keyboard takes over
//   - the same for two mice
//   - a gamepad on either port reaches pad, the OR of both
//   - the keyboard LEDs reach both hosts, in HID order {scroll, caps, num}
//   iverilog -g2005 -o tb.vvp tb_usb_ports.v ../../hw/rtl/port/usb_ports.v ../../hw/rtl/port/usbh_*.v && vvp tb.vvp
`timescale 1ns/1ps
module tb_usb_ports;

reg usbclk = 0, usbrst_n = 0;
always #41.5 usbclk = ~usbclk;

tri0 p1, m1, p2, m2;
reg  [2:0] leds = 3'd0;
wire [1:0] typ1, typ2;
wire       k_rep, k_on, m_rep, m_on;
wire [7:0] k_mod, k_1, k_2, k_3, k_4, m_btn, m_dx, m_dy;
wire [11:0] pad;

usb_ports up (
    .usbclk(usbclk), .usbrst_n(usbrst_n),
    .usb1_dp(p1), .usb1_dm(m1), .usb2_dp(p2), .usb2_dm(m2), .leds(leds),
    .typ1(typ1), .typ2(typ2), .conerr1(), .conerr2(),
    .k_rep(k_rep), .k_on(k_on), .k_mod(k_mod), .k_1(k_1), .k_2(k_2), .k_3(k_3), .k_4(k_4),
    .m_rep(m_rep), .m_on(m_on), .m_btn(m_btn), .m_dx(m_dx), .m_dy(m_dy),
    .pad(pad), .dbg_wd(), .dbg_diag(), .dbg_conn()
);

integer errors = 0;
task check(input c, input [8*48-1:0] what);
    if (!c) begin $display("FAIL: %0s", what); errors = errors + 1; end
endtask

// per port: device type and the report fields (a port's keyboard / mouse fields come from the same buffer)
reg [1:0] t1 = 0, t2 = 0;
reg       r1 = 0, r2 = 0;
reg [7:0] f1 = 8'h11, f2 = 8'h22;
reg [11:0] gp1 = 0, gp2 = 0;
initial begin
    force up.typ1 = t1;  force up.typ2 = t2;
    force up.rep1 = r1;  force up.rep2 = r2;
end
always @* begin
    force up.mod1 = f1; force up.a1 = f1 + 1; force up.b1 = f1 + 2; force up.c1 = f1 + 3; force up.d1 = f1 + 4;
    force up.mb1 = f1;  force up.mx1 = f1 + 1; force up.my1 = f1 + 2;
    force up.mod2 = f2; force up.a2 = f2 + 1; force up.b2 = f2 + 2; force up.c2 = f2 + 3; force up.d2 = f2 + 4;
    force up.mb2 = f2;  force up.mx2 = f2 + 1; force up.my2 = f2 + 2;
    force up.g1 = gp1;  force up.g2 = gp2;
end

// count what comes out, and the fields seen with each report
integer nk = 0, nm = 0;
reg [7:0] lk_mod, lk_4, lm_btn, lm_dy;
always @(posedge usbclk) begin
    if (k_rep) begin nk = nk + 1; lk_mod = k_mod; lk_4 = k_4; end
    if (m_rep) begin nm = nm + 1; lm_btn = m_btn; lm_dy = m_dy; end
end
// k_on / m_on low for at least one clock between two owners
integer k_off = 0, m_off = 0;
always @(posedge usbclk) begin
    if (!k_on) k_off = k_off + 1;
    if (!m_on) m_off = m_off + 1;
end

task clocks(input integer n); repeat (n) @(posedge usbclk); endtask
task pulse(input p);            // one report strobe on port 1 (p 0) or port 2 (p 1)
    begin
        @(negedge usbclk); if (p) r2 = 1; else r1 = 1;
        @(negedge usbclk); r1 = 0; r2 = 0;
        clocks(2);
    end
endtask

integer k0, m0;
initial begin
    clocks(4); usbrst_n = 1; clocks(4);
    check(!k_on && !m_on, "nothing attached: no owners");

    // ---- keyboard on port 2, mouse on port 1
    @(negedge usbclk); t2 = 2'd1; t1 = 2'd2;
    clocks(3);
    check(k_on && m_on, "keyboard and mouse recognised");
    pulse(1);
    check(nk == 1 && nm == 0, "port 2 keyboard report -> k_rep only");
    check(lk_mod == 8'h22 && lk_4 == 8'h26, "keyboard fields from port 2");
    pulse(0);
    check(nk == 1 && nm == 1, "port 1 mouse report -> m_rep only");
    check(lm_btn == 8'h11 && lm_dy == 8'h13, "mouse fields from port 1");

    // ---- swap them: unplug both, keyboard on port 1, mouse on port 2
    @(negedge usbclk); t1 = 0; t2 = 0; clocks(3);
    check(!k_on && !m_on, "both unplugged: no owners");
    @(negedge usbclk); t1 = 2'd1; t2 = 2'd2; clocks(3);
    pulse(0); pulse(1);
    check(nk == 2 && nm == 2, "swapped: one report each");
    check(lk_mod == 8'h11 && lk_4 == 8'h15, "swapped: keyboard fields from port 1");
    check(lm_btn == 8'h22 && lm_dy == 8'h24, "swapped: mouse fields from port 2");

    // ---- two keyboards: port 1 owns; port 2's reports are dropped
    @(negedge usbclk); t2 = 2'd1; clocks(3);
    k0 = nk;
    pulse(1);
    check(nk == k0, "second keyboard's report dropped");
    pulse(0);
    check(nk == k0 + 1 && lk_mod == 8'h11, "owner keyboard still reports");
    // the owner goes: a gap, then port 2 takes over
    k_off = 0;
    @(negedge usbclk); t1 = 0; clocks(4);
    check(k_off >= 1, "k_on low between two keyboards");
    check(k_on, "second keyboard takes over");
    pulse(1);
    check(nk == k0 + 2 && lk_mod == 8'h22, "second keyboard reports");
    // the old owner comes back: it does not steal the translator
    @(negedge usbclk); t1 = 2'd1; clocks(3);
    pulse(0);
    check(nk == k0 + 2, "returning keyboard does not take over");
    @(negedge usbclk); t1 = 0; t2 = 0; clocks(3);

    // ---- two mice: the same
    @(negedge usbclk); t2 = 2'd2; clocks(3);
    @(negedge usbclk); t1 = 2'd2; clocks(3);
    m0 = nm;
    pulse(0);
    check(nm == m0, "second mouse's report dropped");
    pulse(1);
    check(nm == m0 + 1 && lm_btn == 8'h22, "owner mouse (port 2) reports");
    m_off = 0;
    @(negedge usbclk); t2 = 0; clocks(4);
    check(m_off >= 1 && m_on, "gap, then port 1 mouse takes over");
    pulse(0);
    check(nm == m0 + 2 && lm_btn == 8'h11, "port 1 mouse reports");
    @(negedge usbclk); t1 = 0; clocks(3);

    // ---- a keyboard report strobe while its port holds a mouse (no keyboard anywhere) is not a keyboard report
    @(negedge usbclk); t1 = 2'd2; clocks(3);
    k0 = nk; pulse(0);
    check(nk == k0, "mouse report is not a keyboard report");
    @(negedge usbclk); t1 = 0; clocks(3);

    // ---- the owner's port changes its type without passing through 0 (the host always does): ownership ends
    @(negedge usbclk); t1 = 2'd1; clocks(3);
    check(k_on, "keyboard on port 1");
    @(negedge usbclk); t1 = 2'd2; clocks(3);
    check(!k_on && m_on, "port 1 now a mouse: no keyboard, a mouse");
    @(negedge usbclk); t1 = 0; clocks(3);

    // ---- gamepads
    @(negedge usbclk); gp1 = 12'hA5A; gp2 = 12'h0F0; t1 = 2'd3; t2 = 0; clocks(2);
    check(pad == 12'hA5A, "pad on port 1");
    @(negedge usbclk); t1 = 0; t2 = 2'd3; clocks(2);
    check(pad == 12'h0F0, "pad on port 2");
    @(negedge usbclk); t1 = 2'd3; clocks(2);
    check(pad == 12'hAFA, "pads on both ports: OR");
    @(negedge usbclk); t1 = 2'd1; t2 = 2'd2; clocks(2);
    check(pad == 12'h000, "no pad: 0");

    // ---- LEDs to both hosts, HID order
    leds = 3'b100;                  // caps (PS/2 {caps, num, scroll})
    clocks(4);
    check(up.h1.kbd_leds == 3'b010 && up.h2.kbd_leds == 3'b010, "caps LED -> both hosts, HID bit 1");
    leds = 3'b001;                  // scroll
    clocks(4);
    check(up.h1.kbd_leds == 3'b100 && up.h2.kbd_leds == 3'b100, "scroll LED -> both hosts, HID bit 2");

    if (errors == 0) $display("PASS tb_usb_ports (%0d keyboard, %0d mouse reports)", nk, nm);
    else             $display("FAIL tb_usb_ports: %0d errors", errors);
    $finish;
end
initial begin #5_000_000; $display("FAIL: timeout"); $finish; end
endmodule
