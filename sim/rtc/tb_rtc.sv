// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// rtc146818 (hw/rtl/port/rtc146818.v), directed, with a fast time base (CLK_HZ = 32768 * 4: a second is 131072
// clocks): the date rolls over (end of month, of year, of century, 28 / 29 February), BCD and binary, 12 and 24 hour;
// UIP comes before each update; the update, alarm and periodic interrupts and register C; SET stops the clock; the
// CMOS RAM holds its bytes. Run: sim/rtc/run.sh
`timescale 1ns/1ps
module tb_rtc;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg a0 = 0, wr = 0, rd = 0; reg [7:0] wd = 0;
reg [7:0] m_a = 0; reg m_w = 0; reg [31:0] m_d = 0;
wire [7:0] rdata; wire irq;
rtc146818 #(.CLK_HZ(32768 * 4)) dut (.clk(clk), .rst_n(rst_n), .a0(a0), .wr(wr), .rd(rd), .wdata(wd), .rdata(rdata),
    .irq(irq), .mgmt_address(m_a), .mgmt_write(m_w), .mgmt_writedata(m_d));

integer errors = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; $display msg; end
localparam SEC = 32768 * 4;

task automatic w(input [6:0] r, input [7:0] d);
    @(negedge clk); a0 = 0; wd = { 1'b0, r }; wr = 1; @(negedge clk); a0 = 1; wd = d; @(negedge clk); wr = 0;
endtask
task automatic r(input [6:0] i, output [7:0] d);
    @(negedge clk); a0 = 0; wd = { 1'b0, i }; wr = 1; @(negedge clk); wr = 0; a0 = 1; rd = 1; @(negedge clk); rd = 0; d = rdata;
endtask
// set the time (SET held while writing), then run
task automatic set_time(input [7:0] b, input [7:0] s, input [7:0] mi, input [7:0] h, input [7:0] dow,
                        input [7:0] d, input [7:0] mo, input [7:0] y, input [7:0] c);
    w(7'h0B, b | 8'h80); w(7'h00, s); w(7'h02, mi); w(7'h04, h); w(7'h06, dow); w(7'h07, d); w(7'h08, mo); w(7'h09, y);
    w(7'h32, c); w(7'h0B, b);
endtask
task automatic wait_update();       // until the next update has completed (UIP fell)
    reg [7:0] v;
    v = 0; while (!v[7]) r(7'h0A, v);
    while (v[7]) r(7'h0A, v);
endtask
task automatic get(output [7:0] s, output [7:0] mi, output [7:0] h, output [7:0] dow, output [7:0] d, output [7:0] mo,
                   output [7:0] y, output [7:0] c);
    r(7'h00, s); r(7'h02, mi); r(7'h04, h); r(7'h06, dow); r(7'h07, d); r(7'h08, mo); r(7'h09, y); r(7'h32, c);
endtask

initial begin : main
    reg [7:0] s, mi, h, dow, d, mo, y, c, v; integer t0, n;
    repeat (3) @(negedge clk); rst_n = 1;
    w(7'h0A, 8'h26);

    // ---- BCD, 24 h: 2099-12-31 23:59:59 Saturday(7) -> 2100-01-01 00:00:00 Sunday(1)
    set_time(8'h02, 8'h59, 8'h59, 8'h23, 8'h07, 8'h31, 8'h12, 8'h99, 8'h20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK({ c, y, mo, d, h, mi, s, dow } == 64'h21_00_01_01_00_00_00_01, ("FAIL century rollover: %h%h-%h-%h %h:%h:%h dow %h", c, y, mo, d, h, mi, s, dow))
    // ---- 28 Feb (non-leap 2023) -> 1 Mar; 28 Feb 2024 -> 29 Feb -> 1 Mar
    set_time(8'h02, 8'h59, 8'h59, 8'h23, 8'h03, 8'h28, 8'h02, 8'h23, 8'h20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK(mo == 8'h03 && d == 8'h01 && dow == 8'h04, ("FAIL 2023-02-28 -> %h-%h dow %h", mo, d, dow))
    set_time(8'h02, 8'h59, 8'h59, 8'h23, 8'h03, 8'h28, 8'h02, 8'h24, 8'h20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK(mo == 8'h02 && d == 8'h29, ("FAIL 2024-02-28 -> %h-%h", mo, d))
    w(7'h0B, 8'h82); w(7'h00, 8'h59); w(7'h02, 8'h59); w(7'h04, 8'h23); w(7'h0B, 8'h02);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK(mo == 8'h03 && d == 8'h01, ("FAIL 2024-02-29 -> %h-%h", mo, d))
    // ---- 30-day month: 30 Apr -> 1 May; minute and hour carries
    set_time(8'h02, 8'h59, 8'h59, 8'h23, 8'h02, 8'h30, 8'h04, 8'h26, 8'h20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK(mo == 8'h05 && d == 8'h01, ("FAIL 30 Apr -> %h-%h", mo, d))
    set_time(8'h02, 8'h59, 8'h09, 8'h09, 8'h02, 8'h15, 8'h06, 8'h26, 8'h20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK(s == 8'h00 && mi == 8'h10 && h == 8'h09, ("FAIL BCD 09:09:59 -> %h:%h:%h", h, mi, s))
    // ---- binary, 24 h: 31 Dec 99 23:59:59 -> 1 Jan 00, century 20 -> 21
    set_time(8'h06, 8'd59, 8'd59, 8'd23, 8'd7, 8'd31, 8'd12, 8'd99, 8'd20);
    wait_update(); get(s, mi, h, dow, d, mo, y, c);
    `CHECK({ c, y, mo, d, h, mi, s } == { 8'd21, 8'd0, 8'd1, 8'd1, 8'd0, 8'd0, 8'd0 }, ("FAIL binary rollover: %0d %0d-%0d-%0d %0d:%0d:%0d", c, y, mo, d, h, mi, s))
    // ---- 12 h BCD: 11:59:59 AM -> 12 PM; 12:59:59 PM -> 1 PM; 11:59:59 PM -> 12 AM next day
    set_time(8'h00, 8'h59, 8'h59, 8'h11, 8'h02, 8'h10, 8'h06, 8'h26, 8'h20);
    wait_update(); r(7'h04, h);
    `CHECK(h == 8'h92, ("FAIL 12 h: 11 AM -> %h", h))
    w(7'h0B, 8'h80); w(7'h00, 8'h59); w(7'h02, 8'h59); w(7'h04, 8'h92); w(7'h0B, 8'h00);
    wait_update(); r(7'h04, h);
    `CHECK(h == 8'h81, ("FAIL 12 h: 12 PM -> %h", h))
    w(7'h0B, 8'h80); w(7'h00, 8'h59); w(7'h02, 8'h59); w(7'h04, 8'h91); w(7'h0B, 8'h00);
    wait_update(); r(7'h04, h); r(7'h07, d);
    `CHECK(h == 8'h12 && d == 8'h11, ("FAIL 12 h: 11 PM -> %h, date %h", h, d))

    // ---- update interrupt: UIE -> IRQ after the update, C reads 90h and clears it
    set_time(8'h12, 8'h10, 8'h00, 8'h12, 8'h02, 8'h10, 8'h06, 8'h26, 8'h20);
    r(7'h0C, v);
    while (!irq) @(negedge clk);
    r(7'h0C, v);
    `CHECK(v[7] && v[4] && !irq, ("FAIL update interrupt: C %h, irq %b", v, irq))
    // ---- alarm: AIE, alarm at the next second (hours / minutes don't-care)
    w(7'h0B, 8'h02); r(7'h00, s);
    w(7'h01, s + 8'h02); w(7'h03, 8'hC0); w(7'h05, 8'hC0); r(7'h0C, v);
    w(7'h0B, 8'h22);
    t0 = $time;
    while (!irq) @(negedge clk);
    r(7'h0C, v);
    `CHECK(v[5] && ($time - t0) / 10 > SEC / 2 && ($time - t0) / 10 < 3 * SEC, ("FAIL alarm: C %h after %0d clocks", v, ($time - t0) / 10))
    // ---- periodic: rate 6 (1024 Hz) -> PF every 32 ticks of 32.768 kHz = 128 clocks here
    w(7'h0B, 8'h42); w(7'h0A, 8'h26); r(7'h0C, v);
    while (!irq) @(negedge clk);
    r(7'h0C, v); t0 = $time;
    while (!irq) @(negedge clk);
    n = ($time - t0) / 10;
    `CHECK(n >= 120 && n <= 130, ("FAIL periodic rate 6: %0d clocks", n))
    w(7'h0A, 8'h2F); r(7'h0C, v);                                   // rate 15: 2 Hz
    while (!irq) @(negedge clk);
    r(7'h0C, v); t0 = $time;
    while (!irq) @(negedge clk);
    n = ($time - t0) / 10;
    `CHECK(n > SEC / 2 - 200 && n < SEC / 2 + 200, ("FAIL periodic rate 15: %0d clocks", n))
    w(7'h0B, 8'h02); r(7'h0C, v);

    // ---- SET: no updates
    w(7'h0B, 8'h82); r(7'h00, s);
    repeat (3 * SEC) @(posedge clk);
    r(7'h00, v);
    `CHECK(v == s, ("FAIL SET: seconds %h -> %h", s, v))
    w(7'h0B, 8'h02);
    // ---- CMOS RAM and D
    w(7'h40, 8'hA5); w(7'h7F, 8'h5A); r(7'h40, v); r(7'h7F, s); r(7'h0D, d);
    `CHECK(v == 8'hA5 && s == 8'h5A && d == 8'h80, ("FAIL CMOS RAM %h %h, D %h", v, s, d))
    // ---- boot_config's image (mgmt)
    @(negedge clk); m_a = 8'h41; m_d = 32'h77; m_w = 1; @(negedge clk); m_w = 0;
    r(7'h41, v);
    `CHECK(v == 8'h77, ("FAIL mgmt write: %h", v))

    if (errors == 0) $display("PASS"); else $display("FAIL (%0d)", errors);
    $finish;
end
initial begin #1_000_000_000; $display("FAIL: timeout"); $finish; end
endmodule
