// PIC acknowledge race (19 Nov 2026): the CPU reads interrupt_vector when it takes an interrupt and
// acknowledges (interrupt_done) a cycle later; if a higher-priority IRQ arrives in between, the PIC must
// still mark in service the IRQ the CPU delivered. ao486's pic.v (before our patch) recomputed the vector every
// cycle, so IRQ 3 was delivered, IRQ 0 marked in service (and its request swallowed): the timer then stopped
// for good under Windows (IRQ 3 = NE2000). Run: make -C sim/pic_race (with tb_pic.sv, the random load test)
`timescale 1ns/1ps
module tb_pic_race;
reg clk = 0, rst_n = 0;
always #10 clk = ~clk;
reg        m_a = 0, m_w = 0, m_r = 0; reg [7:0] m_wd = 0;
reg [15:0] irq = 0;
reg        done = 0;
wire       do_; wire [7:0] vec; wire [7:0] m_rd, s_rd; wire [47:0] st;
pic_pair dut (.clk(clk), .rst_n(rst_n), .m_a0(m_a), .m_wr(m_w), .m_rd(m_r), .s_a0(1'b0), .s_wr(1'b0), .s_rd(1'b0),
    .wdata(m_wd), .m_rdata(m_rd), .s_rdata(s_rd), .irq(irq), .interrupt_do(do_), .interrupt_vector(vec),
    .interrupt_done(done), .dbg_state(st));
task wr(input a, input [7:0] d); begin @(negedge clk); m_a = a; m_wd = d; m_w = 1; @(negedge clk); m_w = 0; end endtask
integer fails = 0, round;
reg [7:0] taken;
initial begin
    repeat (3) @(negedge clk); rst_n = 1;
    wr(0, 8'h11); wr(1, 8'h50); wr(1, 8'h04); wr(1, 8'h01);     // ICW1-4: vectors 50h-57h, 8086 mode
    wr(1, 8'h00);                                               // all unmasked
    for (round = 0; round < 4; round = round + 1) begin
        @(negedge clk); irq[3] = 1;                             // IRQ 3 (edge)
        wait (do_); @(negedge clk);
        irq[0] = 1;                                             // IRQ 0 rises (its IRR bit: this cycle's end)
        @(negedge clk); taken = vec;                            // the CPU takes IRQ 3: reads the vector...
        @(negedge clk); done = 1;                               // ...and acknowledges a cycle later
        @(negedge clk); done = 0;
        @(negedge clk);
        if (st[39:32] !== (8'd1 << taken[2:0])) begin
            $display("FAIL: delivered vector %h, master ISR %b", taken, st[39:32]); fails = fails + 1;
        end
        wr(0, 8'h60 | taken[2:0]);                              // the handler's specific EOI
        irq[3] = 0;
        // the timer must still get through
        wait (do_); @(negedge clk); taken = vec; done = 1; @(negedge clk); done = 0;
        if (taken !== 8'h50) begin $display("FAIL: next vector %h, expected 50 (IRQ 0)", taken); fails = fails + 1; end
        wr(0, 8'h60); irq[0] = 0;
        repeat (4) @(negedge clk);
    end
    if (fails == 0) $display("PASS"); else $display("FAIL (%0d)", fails);
    $finish;
end
initial begin #200000; $display("FAIL: timeout"); $finish; end
endmodule
