// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// pit8254 (hw/rtl/port/pit8254.v), directed: the 1.193182 MHz rate, mode 2 / 3 periods (even, odd, BCD), the counter
// latch and read-back commands, mode 0 on counter 2 gated through port 61h (OUT2 in 61h bit 5), mode 4's single
// strobe, mode 1 retrigger. Times are counted in PIT clocks (dut.tick). Run: sim/pit_test/run.sh
`timescale 1ns/1ps
module tb_pit;
reg clk = 0, rst_n = 0;
always #10 clk = ~clk;                          // 50 MHz

reg  [1:0] a = 0; reg wr = 0, rd = 0, p61_wr = 0; reg [7:0] wd = 0;
wire [7:0] rdata, p61; wire irq0, spk;
pit8254 #(.CLK_HZ(50_000_000)) dut (.clk(clk), .rst_n(rst_n), .a(a), .wr(wr), .rd(rd), .wdata(wd), .rdata(rdata),
    .p61_wr(p61_wr), .p61_rdata(p61), .irq0(irq0), .speaker(spk));

integer errors = 0;
`define CHECK(c, msg) if (!(c)) begin errors++; $display msg; end

task automatic out_b(input [1:0] ad, input [7:0] d);
    @(negedge clk); a = ad; wd = d; wr = 1; @(negedge clk); wr = 0;
endtask
task automatic out61(input [7:0] d);
    @(negedge clk); wd = d; p61_wr = 1; @(negedge clk); p61_wr = 0;
endtask
task automatic in_b(input [1:0] ad, output [7:0] d);
    @(negedge clk); a = ad; rd = 1; @(negedge clk); rd = 0; d = rdata;
endtask

// PIT clocks since the start
integer ticks = 0;
always @(posedge clk) if (dut.tick) ticks++;
task automatic wait_ticks(input integer n);
    integer t0; t0 = ticks; while (ticks < t0 + n) @(posedge clk);
endtask

// the period and high time of a signal, in PIT clocks, over a few cycles
task automatic measure(input integer ch, input integer cycles, output integer period, output integer high);
    integer r0, r1, f1; bit s, q;
    q = (ch == 0) ? irq0 : dut.out[2];
    while (1) begin @(posedge clk); s = (ch == 0) ? irq0 : dut.out[2]; if (s && !q) break; q = s; end
    r0 = ticks;
    repeat (cycles) begin
        q = 1;
        while (1) begin @(posedge clk); s = (ch == 0) ? irq0 : dut.out[2]; if (!s && q) begin f1 = ticks; end if (s && !q) break; q = s; end
    end
    r1 = ticks; period = (r1 - r0) / cycles; high = period - (r1 - f1);
endtask

initial begin : main
    integer p, h, t0, n; reg [7:0] lo, hi, st; reg [15:0] v1, v2;
    repeat (3) @(negedge clk); rst_n = 1;

    // ---- rate: 1 ms = 1193.182 PIT clocks
    t0 = ticks; repeat (50000 * 4) @(posedge clk);
    `CHECK(ticks - t0 >= 4772 && ticks - t0 <= 4773, ("FAIL rate: %0d PIT clocks in 4 ms", ticks - t0))

    // ---- counter 0, mode 2, 1000: period 1000, low for one clock
    out_b(3, 8'h34); out_b(0, 8'hE8); out_b(0, 8'h03);
    measure(0, 3, p, h);
    `CHECK(p == 1000 && h == 999, ("FAIL mode 2: period %0d high %0d", p, h))
    // ---- mode 3, 1000 and 1001: 500 / 500, 501 / 500
    out_b(3, 8'h36); out_b(0, 8'hE8); out_b(0, 8'h03);
    measure(0, 3, p, h);
    `CHECK(p == 1000 && h == 500, ("FAIL mode 3 even: period %0d high %0d", p, h))
    out_b(3, 8'h36); out_b(0, 8'hE9); out_b(0, 8'h03);
    measure(0, 3, p, h);
    `CHECK(p == 1001 && h == 501, ("FAIL mode 3 odd: period %0d high %0d", p, h))
    // ---- BCD mode 2, 0400h = 400
    out_b(3, 8'h35); out_b(0, 8'h00); out_b(0, 8'h04);
    measure(0, 3, p, h);
    `CHECK(p == 400 && h == 399, ("FAIL mode 2 BCD: period %0d high %0d", p, h))
    // ---- a new count in mode 2 takes effect at the next period
    out_b(3, 8'h34); out_b(0, 8'hE8); out_b(0, 8'h03);
    measure(0, 1, p, h);
    out_b(0, 8'hF4); out_b(0, 8'h01);                                   // 500
    measure(0, 1, p, h);                                                // (the current period ends at 1000)
    measure(0, 2, p, h);
    `CHECK(p == 500, ("FAIL mode 2 new count: period %0d", p))

    // ---- latch: two latched reads a while apart, decreasing, in range; the latch holds through counting
    out_b(3, 8'h34); out_b(0, 8'h00); out_b(0, 8'h00);                  // 65536
    wait_ticks(10);
    out_b(3, 8'h00); wait_ticks(5); in_b(0, lo); in_b(0, hi); v1 = { hi, lo };
    wait_ticks(100);
    out_b(3, 8'h00); in_b(0, lo); in_b(0, hi); v2 = { hi, lo };
    `CHECK(v1 > v2 && v1 - v2 >= 100 && v1 - v2 <= 110, ("FAIL latch: %h then %h", v1, v2))

    // ---- read-back: status of counter 0 (mode 2, LSB+MSB, binary, OUT high, count loaded) then its count
    out_b(3, 8'b1100_0010); in_b(0, st); in_b(0, lo); in_b(0, hi);
    `CHECK(st == 8'b1_0_11_010_0, ("FAIL read-back status %b", st))
    `CHECK({ hi, lo } <= v2, ("FAIL read-back count %h after %h", { hi, lo }, v2))
    // null count right after a control word
    out_b(3, 8'h34); out_b(3, 8'b1110_0010); in_b(0, st);
    `CHECK(st[6] == 1'b1, ("FAIL null count not set: %b", st))
    out_b(0, 8'h10); out_b(0, 8'h00); wait_ticks(3); out_b(3, 8'b1110_0010); in_b(0, st);
    `CHECK(st[6] == 1'b0, ("FAIL null count still set after the load: %b", st))

    // ---- counter 2, mode 0, gated through 61h: OUT2 (61h bit 5) high N+1 clocks after the write; gate low pauses
    out61(8'h00);
    out_b(3, 8'hB0); out_b(2, 8'd100); out_b(2, 8'd0);
    `CHECK(p61[5] == 1'b0, ("FAIL mode 0: OUT2 high after the write"))
    out61(8'h01); t0 = ticks;
    while (!p61[5]) @(posedge clk);
    `CHECK(ticks - t0 >= 100 && ticks - t0 <= 102, ("FAIL mode 0: OUT2 after %0d clocks", ticks - t0))
    out_b(3, 8'hB0); out_b(2, 8'd200); out_b(2, 8'd0); t0 = ticks;
    wait_ticks(50); out61(8'h00); wait_ticks(300);
    `CHECK(p61[5] == 1'b0, ("FAIL mode 0: counted with gate low"))
    out61(8'h01);
    while (!p61[5]) @(posedge clk);
    `CHECK(ticks - t0 >= 500 && ticks - t0 <= 504, ("FAIL mode 0 gated: OUT2 after %0d clocks", ticks - t0))
    // speaker: counter 2 square wave, 61h = 3
    out_b(3, 8'hB6); out_b(2, 8'd10); out_b(2, 8'd0); out61(8'h03);
    measure(2, 3, p, h);
    `CHECK(p == 10 && h == 5, ("FAIL speaker square wave: period %0d high %0d", p, h))
    `CHECK(p61[3:0] == 4'h3, ("FAIL 61h bits 3:0 read %h", p61[3:0]))

    // ---- mode 4: one strobe, low for one clock, not again when the count wraps
    out_b(3, 8'h38); out_b(0, 8'd50); out_b(0, 8'd0); t0 = ticks;
    while (irq0) @(posedge clk);
    `CHECK(ticks - t0 >= 50 && ticks - t0 <= 52, ("FAIL mode 4: strobe after %0d clocks", ticks - t0))
    @(posedge clk); while (!irq0) @(posedge clk);
    t0 = ticks; n = 0;
    while (ticks < t0 + 66000) begin @(posedge clk); if (!irq0) n++; end
    `CHECK(n == 0, ("FAIL mode 4 strobed again"))

    // ---- mode 1 on counter 2: a gate edge starts it (OUT low for N), a retrigger restarts it
    out_b(3, 8'hB2); out_b(2, 8'd40); out_b(2, 8'd0); out61(8'h00);
    wait_ticks(5);
    `CHECK(p61[5] == 1'b1, ("FAIL mode 1: OUT low before a trigger"))
    out61(8'h01); t0 = ticks;
    wait_ticks(4);
    `CHECK(p61[5] == 1'b0, ("FAIL mode 1: OUT not low after the trigger"))
    wait_ticks(20); out61(8'h00); out61(8'h01);                         // retrigger at ~24
    while (!p61[5]) @(posedge clk);
    `CHECK(ticks - t0 >= 63 && ticks - t0 <= 67, ("FAIL mode 1 retrigger: OUT high after %0d clocks", ticks - t0))

    if (errors == 0) $display("PASS"); else $display("FAIL (%0d)", errors);
    $finish;
end
initial begin #200_000_000; $display("FAIL: timeout"); $finish; end
endmodule
