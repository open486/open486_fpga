// fpu3n_mul against a * b: random, edge (all ones, single bits), back to back
`timescale 1ns/1ps
module tb_mul;
reg clk = 0; always #5 clk = ~clk;
reg v = 0; reg [63:0] a = 0, b = 0; reg [15:0] sb = 0;
wire ov, ostk; wire [127:0] op; wire [15:0] osb;
fpu3n_mul #(.SW(16)) u (.clk(clk), .in_v(v), .in_a(a), .in_b(b), .in_sb(sb), .out_v(ov), .out_p(op), .out_stk(ostk), .out_sb(osb));
reg [127:0] exp_p [0:65535];
integer n = 0, k = 0, fails = 0, seed = 1, N = 200000, i;
function [63:0] rnd64(input integer s); begin rnd64 = { $random(seed), $random(seed) }; end endfunction
initial begin
    if ($value$plusargs("seed=%d", seed)) ;
    if ($value$plusargs("n=%d", N)) ;
    for (i = 0; i < N; i = i + 1) begin
        @(negedge clk);
        case (i % 8)
        0: begin a = {64{1'b1}}; b = rnd64(0); end
        1: begin a = 64'd1 << ($random(seed) & 63); b = 64'd1 << ($random(seed) & 63); end
        2: begin a = {64{1'b1}}; b = {64{1'b1}}; end
        default: begin a = rnd64(0); b = rnd64(0); if ($random(seed) & 1) a = a >> ($random(seed) & 63); end
        endcase
        v = ($random(seed) & 3) != 0; sb = n[15:0];
        if (v) begin exp_p[n[15:0]] = a * b; n = n + 1; end
    end
    @(negedge clk) v = 0;
    repeat (10) @(negedge clk);
    if (k != n) begin $display("count %0d / %0d", k, n); fails = fails + 1; end
    $display("%0d products, %0d failures", k, fails);
    if (fails) $display("RESULT: FAIL"); else $display("RESULT: PASS"); $finish;
end
always @(negedge clk) if (ov) begin

    if (osb != k[15:0] || op !== exp_p[osb] || ostk !== (exp_p[osb][60:0] != 0)) begin
        if (fails < 10) $display("FAIL %0d: %h exp %h stk %b", k, op, exp_p[osb], ostk);
        fails = fails + 1;
    end
    k = k + 1;
end
endmodule
