// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_mul: 64 x 64 -> 128-bit unsigned product in DSP48E1 tiles (docs/CORE3_FPU.md, FPU3N unit 1). Shared by
// MUL, the divide / square-root iteration and the transcendental microcode (through fpu3n_dp / fpu3n_div).
// Pipelined, one product per cycle, latency 5 (in_v at cycle 0 -> out_v at cycle 5). Inputs must come from flops.
//   A = a3:a2:a1:a0 (13 / 17 / 17 / 17 bits), B = b2:b1:b0 (16 / 24 / 24 bits). Row i = a_i * B by a cascade of
//   three DSPs (M1-M3, each multiply + add in the DSP's own registers): P_i0 = a_i b0, P_i1 = a_i b1 + (P_i0 >> 24),
//   P_i2 = a_i b2 + (P_i1 >> 24); the low 24 bits of P_i0 / P_i1 are final. The rows at 2^0 / 2^17 / 2^34 / 2^51 are
//   4:2 compressed and the low 64 bits added in M4 (carry-select halves), the high 64 bits in M5.
// Outputs: out_p = the full product; out_stk = (P[60:0] != 0), the sticky bit below a 67-bit rounding window, from a
// carry-free zero test in M4. Level budget (13.333 ns): M1-M3 DSP only, M4 CSA (2) + 33-bit add (carry chain) + 2:1,
// M5 33-bit add + 2:1.
module fpu3n_mul #(
    parameter SW = 1                            // sideband bits carried with the product
) (
    input               clk,
    input               in_v,
    input       [63:0]  in_a,
    input       [63:0]  in_b,
    input       [SW-1:0] in_sb,
    output reg          out_v,
    output     [127:0]  out_p,
    output reg          out_stk,
    output reg [SW-1:0] out_sb
);

(* use_dsp = "yes" *) reg [40:0] m1_p0 [0:3];
(* use_dsp = "yes" *) reg [41:0] m2_p1 [0:3];
(* use_dsp = "yes" *) reg [34:0] m3_p2 [0:3];
reg  [16:0] m1_a [0:3];
reg  [16:0] m2_a [0:3];
reg  [23:0] m1_b1;
reg  [15:0] m1_b2, m2_b2;
reg  [23:0] m2_l0 [0:3];
reg  [23:0] m3_l0 [0:3];
reg  [23:0] m3_l1 [0:3];
reg         m1_v, m2_v, m3_v, m4_v;
reg  [SW-1:0] m1_sb, m2_sb, m3_sb, m4_sb;
wire [16:0] ai [0:3];
assign ai[0] = in_a[16:0]; assign ai[1] = in_a[33:17]; assign ai[2] = in_a[50:34]; assign ai[3] = { 4'd0, in_a[63:51] };
integer mi;
always @(posedge clk) begin
    for (mi = 0; mi < 4; mi = mi + 1) begin
        m1_p0[mi] <= ai[mi] * in_b[23:0];
        m1_a[mi]  <= ai[mi];
        m2_p1[mi] <= m1_a[mi] * m1_b1 + { 25'd0, m1_p0[mi][40:24] };
        m2_a[mi]  <= m1_a[mi];
        m2_l0[mi] <= m1_p0[mi][23:0];
        m3_p2[mi] <= m2_a[mi] * m2_b2 + { 17'd0, m2_p1[mi][41:24] };
        m3_l0[mi] <= m2_l0[mi];
        m3_l1[mi] <= m2_p1[mi][23:0];
    end
    m1_b1 <= in_b[47:24]; m1_b2 <= in_b[63:48]; m2_b2 <= m1_b2;
    m1_v <= in_v; m2_v <= m1_v; m3_v <= m2_v; m4_v <= m3_v; out_v <= m4_v;
    m1_sb <= in_sb; m2_sb <= m1_sb; m3_sb <= m2_sb; m4_sb <= m3_sb; out_sb <= m4_sb;
end

wire [80:0] m_row [0:3];
genvar gr;
generate for (gr = 0; gr < 4; gr = gr + 1) begin : g_row
    assign m_row[gr] = { m3_p2[gr][32:0], m3_l1[gr], m3_l0[gr] };
end endgenerate
wire [131:0] r0 = { 51'd0, m_row[0] };
wire [131:0] r1 = { 34'd0, m_row[1], 17'd0 };
wire [131:0] r2 = { 17'd0, m_row[2], 34'd0 };
wire [131:0] r3 = { m_row[3], 51'd0 };
wire [131:0] cs1_s = r0 ^ r1 ^ r2;
wire [131:0] cs1_c = { (r0[130:0] & r1[130:0]) | (r0[130:0] & r2[130:0]) | (r1[130:0] & r2[130:0]), 1'b0 };
wire [131:0] cs2_s = cs1_s ^ cs1_c ^ r3;
wire [131:0] cs2_c = { (cs1_s[130:0] & cs1_c[130:0]) | (cs1_s[130:0] & r3[130:0]) | (cs1_c[130:0] & r3[130:0]), 1'b0 };
// M4: the low 64 bits (carry-select halves) and the sticky test (s + c = 0 mod 2^61 iff (s_i ^ c_i) == (s_{i-1} | c_{i-1}))
wire [32:0] m4_lo = { 1'b0, cs2_s[31:0] } + { 1'b0, cs2_c[31:0] };
(* keep = "true" *) wire [32:0] m4_h0 = { 1'b0, cs2_s[63:32] } + { 1'b0, cs2_c[63:32] };
(* keep = "true" *) wire [32:0] m4_h1 = { 1'b0, cs2_s[63:32] } + { 1'b0, cs2_c[63:32] } + 33'd1;
wire [32:0] m4_hs = m4_lo[32] ? m4_h1 : m4_h0;
wire [60:0] m4_zt = (cs2_s[60:0] ^ cs2_c[60:0]) ~^ { cs2_s[59:0] | cs2_c[59:0], 1'b0 };
reg  [63:0] m4_s, m4_c, m4_l;
reg         m4_cy, m4_stk;
always @(posedge clk) begin
    m4_s <= cs2_s[127:64]; m4_c <= cs2_c[127:64];
    m4_l <= { m4_hs[31:0], m4_lo[31:0] }; m4_cy <= m4_hs[32]; m4_stk <= !(&m4_zt);
end
// M5: the high 64 bits
wire [32:0] m5_lo = { 1'b0, m4_s[31:0] } + { 1'b0, m4_c[31:0] } + { 32'd0, m4_cy };
(* keep = "true" *) wire [31:0] m5_h0 = m4_s[63:32] + m4_c[63:32];
(* keep = "true" *) wire [31:0] m5_h1 = m4_s[63:32] + m4_c[63:32] + 32'd1;
reg  [63:0] m5_h, m5_l;
always @(posedge clk) begin
    m5_h <= { m5_lo[32] ? m5_h1 : m5_h0, m5_lo[31:0] }; m5_l <= m4_l; out_stk <= m4_stk;
end
assign out_p = { m5_h, m5_l };

endmodule
