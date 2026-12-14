// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu_fpipe (hw/rtl/fpu/fpu_fpipe.v) against fpu_arith on random add / subtract / multiply of normal finite operands,
// all exceptions masked, random precision and rounding control: every result, PE / UE / OE and C1 must be equal.
// The pipe takes one operation per cycle (back to back, with random gaps); fpu_arith runs the same list one by one.
// Exponents are biased toward the ends of the range (overflow, underflow, denormal results) and toward equal
// exponents (cancellation).  iverilog -g2005 -o t tb_fpipe.v ../../hw/rtl/fpu/fpu_fpipe.v ../../hw/rtl/fpu/fpu_arith.v
//                          && vvp t [+n=N] [+seed=S]
`timescale 1ns/1ps
module tb_fpipe;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
integer N, seed, i, j, nfail = 0, nout = 0;
reg     h1 = 0, h2 = 0;
initial begin if (!$value$plusargs("n=%d", N)) N = 20000; if (!$value$plusargs("seed=%d", seed)) seed = 1; end

reg  [79:0] va [0:65535], vb [0:65535];
reg  [1:0]  vop [0:65535], vpc [0:65535], vrc [0:65535];
reg  [79:0] gr [0:65535]; reg [5:0] gexc [0:65535]; reg gc1 [0:65535];

function [14:0] rexp(input integer dummy);
    integer t;
    begin
        t = $urandom % 8;
        if (t == 0)      rexp = 15'd1 + ($urandom % 64);                 // near the bottom
        else if (t == 1) rexp = 15'h7FFE - ($urandom % 64);              // near the top
        else if (t == 2) rexp = 15'd16383 + ($urandom % 8) - 4;          // around 1.0 (cancellation, equal exponents)
        else             rexp = 15'd1 + ($urandom % 32765);
    end
endfunction
function [63:0] rman(input integer dummy);
    reg [63:0] m;
    begin
        m = { $urandom, $urandom };
        if ($urandom % 4 == 0) m = m & ~((64'd1 << ($urandom % 64)) - 1);  // trailing zeros (exact results)
        rman = m | 64'h8000_0000_0000_0000;
    end
endfunction

// the pipe
reg         in_v = 0; reg [1:0] in_op, in_pc, in_rc; reg [79:0] in_a, in_b; reg [7:0] in_tag = 0;
wire        out_v; wire [7:0] out_tag; wire [79:0] out_r; wire [5:0] out_exc; wire out_c1;
fpu_fpipe dut (.clk(clk), .rst_n(rst_n), .kill(1'b0), .in_v(in_v), .in_op(in_op), .in_a(in_a), .in_b(in_b), .in_pc(in_pc),
               .in_rc(in_rc), .in_tag(in_tag), .out_v(out_v), .out_tag(out_tag), .out_r(out_r), .out_exc(out_exc), .out_c1(out_c1),
                .xm_use(1'b0), .xm_a(64'd0), .xm_b(64'd0), .p3_o());
// results may come out of order (an add overtakes a multiply): the tag is the operation's number mod 256
integer issued = 0, ri;
always @(posedge clk) if (out_v) begin
    ri = (issued & ~255) | out_tag; if (ri >= issued) ri = ri - 256;
    gr[ri] = out_r; gexc[ri] = out_exc; gc1[ri] = out_c1; nout = nout + 1;
end

// the reference
reg         a_start = 0; reg [3:0] a_op; reg [79:0] a_a, a_b; reg [15:0] a_cw;
wire        a_done, a_wr, a_c1, a_qrnd; wire [79:0] a_r; wire [5:0] a_exc; wire [63:0] a_q;
fpu_arith ref_u (.clk(clk), .rst_n(rst_n), .start(a_start), .op(a_op), .scale(18'sd0), .den(2'b00), .a(a_a), .b(a_b),
                 .cw(a_cw), .fmt(2'd0), .done(a_done), .r(a_r), .wr(a_wr), .exc(a_exc), .c1(a_c1), .q_o(a_q), .qrnd(a_qrnd));

initial begin
    void'($urandom(seed));
    for (i = 0; i < N; i = i + 1) begin
        va[i] = { $urandom % 2 == 1, rexp(0), rman(0) };
        vb[i] = { $urandom % 2 == 1, rexp(0), rman(0) };
        if ($urandom % 6 == 0) vb[i][78:64] = va[i][78:64];                // equal exponents
        if ($urandom % 12 == 0) vb[i] = { ~va[i][79], va[i][78:0] };      // exact cancellation (x + -x)
        vop[i] = $urandom % 3; vrc[i] = $urandom % 4;
        vpc[i] = ($urandom % 3 == 0) ? 2'b00 : ($urandom % 2) ? 2'b10 : 2'b11;
    end
    repeat (3) @(posedge clk); rst_n = 1; @(posedge clk);
    // the pipe: back to back, with occasional gaps
    // (as the issuer: no add / subtract 2 cycles after a multiply - h1 / h2: a multiply entered 1 / 2 cycles ago)
    for (i = 0; i < N; i = i + 1) begin
        while (vop[i] != 2'd2 && h2) begin in_v <= 0; @(posedge clk); h2 = h1; h1 = 0; end
        in_v <= 1; in_op <= vop[i]; in_a <= va[i]; in_b <= vb[i]; in_pc <= vpc[i]; in_rc <= vrc[i]; in_tag <= i[7:0];
        issued = i + 1;
        @(posedge clk); h2 = h1; h1 = vop[i] == 2'd2;
        if ($urandom % 5 == 0) begin in_v <= 0; repeat ($urandom % 3) begin @(posedge clk); h2 = h1; h1 = 0; end end
    end
    in_v <= 0;
    repeat (20) @(posedge clk);
    if (nout != N) begin $display("FAIL: %0d results for %0d operations", nout, N); nfail = nfail + 1; end
    // the reference, one by one, compared
    for (i = 0; i < N; i = i + 1) begin
        a_op <= { 2'b00, vop[i] }; a_a <= va[i]; a_b <= vb[i]; a_cw <= { 4'b0000, vrc[i], vpc[i], 2'b01, 6'h3F };
        a_start <= 1; @(posedge clk); a_start <= 0;
        while (!a_done) @(posedge clk);
        #1;
        if (a_r !== gr[i] || a_exc !== gexc[i] || a_c1 !== gc1[i] || !a_wr) begin
            nfail = nfail + 1;
            if (nfail <= 10) $display("FAIL %0d: op %0d pc %b rc %b  a %h b %h\n   ref %h exc %b c1 %b wr %b\n   got %h exc %b c1 %b",
                                      i, vop[i], vpc[i], vrc[i], va[i], vb[i], a_r, a_exc, a_c1, a_wr, gr[i], gexc[i], gc1[i]);
        end
        @(posedge clk);
    end
    j = 0; for (i = 0; i < N; i = i + 1) if (gexc[i][3]) j = j + 1;
    $write("coverage: overflow %0d", j);
    j = 0; for (i = 0; i < N; i = i + 1) if (gexc[i][4]) j = j + 1;
    $write(", underflow (denormal / zero results) %0d", j);
    j = 0; for (i = 0; i < N; i = i + 1) if (gr[i][78:0] == 79'd0) j = j + 1;
    $write(", zero results %0d", j);
    j = 0; for (i = 0; i < N; i = i + 1) if (!gexc[i][5]) j = j + 1;
    $display(", exact %0d", j);
    $display("%0d operations, %0d failures", N, nfail);
    if (nfail == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end
endmodule
