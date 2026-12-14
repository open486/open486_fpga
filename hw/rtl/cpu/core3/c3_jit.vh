// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_jit.vh: simulation-only timing jitter (C3_JITTER). Included at the top of the files that use it (outside a
// module; the guard defines the module once). Each site instantiates c3_jit with its own ID and ANDs ~j into a
// handshake it may legally delay (an accept, a ready, an acknowledge): j is a register, so it adds no loop.
// Run time: +jseed=N (0 or absent: j stays 0 - the build behaves as without jitter), +jpct=P (default 25: the chance
// in percent of a stall cycle; also storms of up to 63 cycles, about 1 in 128 cycles), +jmask=HEX (sites on, bit ID % 32;
// default all).
`ifndef C3_JIT_VH
`define C3_JIT_VH
`ifdef C3_JITTER
module c3_jit #(parameter integer ID = 1) (input clk, output reg j);
reg [31:0] s;
integer    seed, pct, run;
reg [31:0] msk;
initial begin
    if (!$value$plusargs("jseed=%d", seed)) seed = 0;
    if (!$value$plusargs("jpct=%d", pct)) pct = 25;
    if (!$value$plusargs("jmask=%h", msk)) msk = 32'hFFFF_FFFF;
    s = (seed * 32'h9E37_79B9) ^ (ID * 32'h85EB_CA6B) ^ 32'h2545_F491;
    if (s == 32'd0) s = 32'd1;
    j = 1'b0; run = 0;
    if (!msk[ID % 32]) seed = 0;
end
always @(posedge clk) begin
    s = s ^ (s << 13); s = s ^ (s >> 17); s = s ^ (s << 5);
    if (seed == 0) j <= 1'b0;
    else if (run > 0) begin run = run - 1; j <= 1'b1; end
    else if (s[31:25] == 7'd0) begin run = { 26'd0, s[5:0] }; j <= 1'b1; end
    else j <= ({ 24'd0, s[15:8] } * 100) < (pct * 256);
end
endmodule
`endif
`endif
// `C3_JIT(wire, instance, ID, clock): a jitter bit (0 without C3_JITTER)
`ifndef C3_JIT_M
`define C3_JIT_M
`ifdef C3_JITTER
`define C3_JIT(n, u, id, ck) wire n; c3_jit #(.ID(id)) u (.clk(ck), .j(n));
`else
`define C3_JIT(n, u, id, ck) wire n = 1'b0;
`endif
`endif
