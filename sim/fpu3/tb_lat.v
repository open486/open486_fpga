// fpu (core 2's) against fpu3: cycles from start to the first store piece / to not busy, for a few instructions.
//   iverilog -g2012 -I hw/rtl/fpu -o tb sim/fpu3/tb_lat.v hw/rtl/fpu/fpu.v hw/rtl/fpu/fpu_arith.v hw/rtl/fpu/fpu_fpipe.v
//            hw/rtl/fpu/fpu_decode.v hw/rtl/fpu3/fpu3.v hw/rtl/fpu3/fpu3_arith.v && vvp tb
`timescale 1ns/1ps
module tb_lat;
reg clk = 0;
always #5 clk = ~clk;
reg rst_n = 0, start = 0, dinv = 0;
reg [10:0] opc = 0;
reg [31:0] din = 0;
wire [31:0] d0, d1;
wire ov0, ov1, b0, b1, i0, i1;
reg ack0 = 0, ack1 = 0;
fpu  u0 (.clk(clk), .rst_n(rst_n), .start(start), .abort(1'b0), .opcode(opc), .op16(1'b0), .pm(1'b1), .ip(32'h0), .cs(16'h0),
         .dp(32'h0), .ds(16'h0), .din(din), .din_valid(dinv), .dout(d0), .out_valid(ov0), .out_word(), .out_skip(),
         .dout_ack(ack0), .busy(b0), .busy_run(), .idle(i0), .ax_we(), .ax(), .ferr(), .status(), .control(), .unimpl());
fpu3 u1 (.clk(clk), .rst_n(rst_n), .start(start), .abort(1'b0), .opcode(opc), .op16(1'b0), .pm(1'b1), .ip(32'h0), .cs(16'h0),
         .dp(32'h0), .ds(16'h0), .din(din), .din_valid(dinv), .dout(d1), .out_valid(ov1), .out_word(), .out_skip(),
         .dout_ack(ack1), .busy(b1), .busy_run(), .idle(i1), .ax_we(), .ax(), .ferr(), .status(), .control(), .unimpl());
integer c, t0a, t1a, t0b, t1b;
always @(posedge clk) c <= c + 1;
task run(input [10:0] o, input integer nin, input [31:0] v0, input [31:0] v1, input st, input [8*24-1:0] name);
    integer k;
    begin
        @(posedge clk); start <= 1; opc <= o; dinv <= nin > 0; din <= v0; t0a = -1; t1a = -1; t0b = -1; t1b = -1;
        @(posedge clk); start <= 0; dinv <= nin > 1; din <= v1;
        @(posedge clk); dinv <= 0;
        for (k = 0; k < 160; k = k + 1) begin
            @(negedge clk);
            if (st && ov0 && t0a < 0) t0a = k; if (st && ov1 && t1a < 0) t1a = k;
            if (!b0 && t0b < 0) t0b = k; if (!b1 && t1b < 0) t1b = k;
            ack0 <= st && ov0 && !ack0; ack1 <= st && ov1 && !ack1;
        end
        ack0 <= 0; ack1 <= 0;
        while (!(i0 && i1)) @(posedge clk);
        $display("%-24s old: piece %3d not busy %3d   new: piece %3d not busy %3d", name, t0a, t0b, t1a, t1b);
    end
endtask
initial begin
    c = 0;
    repeat (3) @(posedge clk); rst_n = 1; repeat (3) @(posedge clk);
    run(11'h1E8, 0, 0, 0, 0, "FLD1");                       // D9 E8
    run(11'h1E8, 0, 0, 0, 0, "FLD1");
    run(11'h510, 0, 0, 0, 1, "FST m64");                    // DD /2
    run(11'h110, 0, 0, 0, 1, "FST m32");                    // D9 /2
    run(11'h518, 0, 0, 0, 1, "FSTP m64");                   // DD /3
    run(11'h500, 2, 32'h0, 32'h3ff00000, 0, "FLD m64");     // DD /0
    run(11'h0C1, 0, 0, 0, 0, "FADD st, st(1)");             // D8 C1
    run(11'h0C9, 0, 0, 0, 0, "FMUL st, st(1)");             // D8 C9
    run(11'h0D1, 0, 0, 0, 0, "FCOM st(1)");                 // D8 D1
    run(11'h0F1, 0, 0, 0, 0, "FDIV st, st(1)");             // D8 F1
    run(11'h1FA, 0, 0, 0, 0, "FSQRT");                      // D9 FA
    run(11'h310, 0, 0, 0, 1, "FIST m32");                   // DB /2
    // back to back FST m64 (as c3_fpx: next start when not busy, a piece acknowledged every other cycle)
    begin : b2b
        integer n, k, s0c, s1c;
        for (n = 0; n < 4; n = n + 1) begin
            @(posedge clk); start <= 1; opc <= 11'h510; s0c = c;
            @(posedge clk); start <= 0;
            k = 0;
            while (k < 2) begin @(negedge clk); if (ov1) begin ack1 <= 1; k = k + 1; @(negedge clk); ack1 <= 0; end end
            while (b1) @(negedge clk);
            $display("b2b FST m64 #%0d (new): %0d cycles", n, c - s0c);
        end
        for (n = 0; n < 2; n = n + 1) begin
            @(posedge clk); start <= 1; opc <= 11'h510; s0c = c;
            @(posedge clk); start <= 0;
            k = 0;
            while (k < 2) begin @(negedge clk); if (ov0) begin ack0 <= 1; k = k + 1; @(negedge clk); ack0 <= 0; end end
            while (b0) @(negedge clk);
            $display("b2b FST m64 #%0d (old): %0d cycles", n, c - s0c);
        end
    end
    $finish;
end
endmodule
