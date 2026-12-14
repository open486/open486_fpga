// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu_fpipe: pipelined x87 add / subtract / multiply for the fast path (docs/FPU_PIPE.md, task #56). One operation
// may enter every cycle - except an add / subtract 2 cycles after a multiply (both would reach the rounding stage
// together; the issuer leaves that slot, and simulation reports it). An add's result leaves 4 cycles after it
// entered, a multiply's 6: results can come out of order (each carries its tag). Only for what the fast path takes: both
// operands normal and finite (exponent field neither 0 nor 7FFFh, integer bit set), all exceptions masked - so the
// results are fpu_arith's (bit-exact: the same alignment, normalization and rounding, split into stages) without
// its special-operand, unmasked-exception and memory-format paths.
//   stage 0  the inputs, registered (in_*)
//   add:     1 swap (larger magnitude first) + align with sticky + add / subtract   2 normalize
//   mul:     1 p1 = na * nb (DSPs)   2 p2   3 p3   4 normalize
//   both:    the rounding, first half (S_RND: precision, the denormalizing shift), then S_RND2 -> out_*
// One rounding stage serves both paths (area: the chip is ~88 % full).
module fpu_fpipe (
    input               clk,
    input               rst_n,
    input               kill,                   // drop everything in flight (the FPU reset / FNINIT)
    input               in_v,
    input       [1:0]   in_op,                  // 0 add, 1 subtract (a - b), 2 multiply
    input       [79:0]  in_a,
    input       [79:0]  in_b,
    input       [1:0]   in_pc,                  // precision control (CW[9:8])
    input       [1:0]   in_rc,                  // rounding control (CW[11:10])
    input       [7:0]   in_tag,                 // the issuer's: which register the result goes to (and its number)
    output reg          out_v,
    output reg  [7:0]   out_tag,
    output reg  [79:0]  out_r,
    output reg  [5:0]   out_exc,                // { PE, UE, OE, ZE, DE, IE }: only PE / UE / OE can be set here
    output reg          out_c1,                 // the result was rounded up
    // (area, 5 Dec 2026) the multiplier is shared with fpu_arith: while xm_use is high it takes xm_a * xm_b, and the
    // product leaves on p3_o 3 cycles later. The two never multiply in the same cycle (fpu_arith runs only when
    // nothing is in flight here, and nothing enters here while it runs); simulation checks it
    input               xm_use,
    input       [63:0]  xm_a,
    input       [63:0]  xm_b,
    output      [127:0] p3_o
);

function [6:0] lzc64(input [63:0] m);           // (as fpu_arith: leading zeros of a 64-bit significand)
    integer i;
    begin
        lzc64 = 7'd64;
        for (i = 0; i < 64; i = i + 1) if (m[i]) lzc64 = 7'd63 - i[6:0];
    end
endfunction

// ---------------------------------------------------------------- stage 0: inputs
wire        kl = kill || !rst_n;                // every valid bit clears on reset as on kill (the pipe is 6 deep)
reg         s0_v;
reg  [1:0]  s0_op, s0_pc, s0_rc;
reg  [7:0]  s0_tag;
reg  [79:0] s0_a, s0_b;
always @(posedge clk) begin
    s0_v <= !kl && in_v;
    s0_op <= in_op; s0_pc <= in_pc; s0_rc <= in_rc; s0_tag <= in_tag; s0_a <= in_a; s0_b <= in_b;
end
wire        a_s = s0_a[79], b_s = s0_b[79] ^ (s0_op == 2'd1);      // subtract = add the negation
wire [14:0] a_e = s0_a[78:64], b_e = s0_b[78:64];
wire [63:0] a_m = s0_a[63:0],  b_m = s0_b[63:0];

// ---------------------------------------------------------------- add: 1 swap + align + add
wire        sw    = b_e > a_e || (b_e == a_e && b_m > a_m);          // the larger magnitude first
wire        x_s   = sw ? b_s : a_s,  y_s = sw ? a_s : b_s;
wire [14:0] x_e   = sw ? b_e : a_e,  y_e = sw ? a_e : b_e;
wire [63:0] x_m   = sw ? b_m : a_m,  y_m = sw ? a_m : b_m;
wire [14:0] al_d  = x_e - y_e;
wire [66:0] ybx   = { y_m, 3'b000 };
wire [66:0] y_al  = (al_d >= 15'd67) ? 67'd1 : (ybx >> al_d) | { 66'd0, |(ybx & ~({67{1'b1}} << al_d)) };
reg         a1_v, a1_s, a1_mul;
reg  [1:0]  a1_pc, a1_rc;
reg  [7:0]  a1_tag;
reg  [67:0] a1_sum;
reg  signed [19:0] a1_e;
always @(posedge clk) begin
    a1_v <= s0_v && !kl; a1_mul <= s0_op == 2'd2; a1_pc <= s0_pc; a1_rc <= s0_rc; a1_tag <= s0_tag;
    a1_s <= x_s;
    // (area, 5 Dec 2026) one adder: x - y = x + ~y + 1 in the same 68 bits
    a1_sum <= { 1'b0, x_m, 3'b000 } + ({ 1'b0, y_al } ^ {68{x_s != y_s}}) + { 67'd0, x_s != y_s };
    a1_e <= $signed({ 5'd0, x_e });
end

// ---------------------------------------------------------------- add: 2 normalize (S_ADDN)
reg  [6:0]  nz;
integer k;
always @* begin
    nz = 7'd67;
    for (k = 0; k < 67; k = k + 1) if (a1_sum[k]) nz = 7'd66 - k[6:0];
end
reg         a2_v, a2_s, a2_zero, a2_mul;
reg  [1:0]  a2_pc, a2_rc;
reg  [7:0]  a2_tag;
reg  signed [19:0] a2_e;
reg  [66:0] a2_m;
always @(posedge clk) begin
    a2_v <= a1_v && !kl; a2_mul <= a1_mul; a2_pc <= a1_pc; a2_rc <= a1_rc; a2_tag <= a1_tag; a2_s <= a1_s;
    a2_zero <= a1_sum == 68'd0;                 // exact cancellation: +0, or -0 rounding toward -inf
    if (a1_sum[67]) begin a2_m <= a1_sum[67:1] | { 66'd0, a1_sum[0] }; a2_e <= a1_e + 20'sd1; end
    else            begin a2_m <= a1_sum[66:0] << nz;                  a2_e <= a1_e - $signed({ 13'd0, nz }); end
end
// ---------------------------------------------------------------- multiply: 1-3 the product (DSPs), 4 normalize
reg  [127:0] p1, p2, p3;
assign p3_o = p3;
// synthesis translate_off
always @(posedge clk) if (xm_use && s0_v && s0_op == 2'd2 && rst_n)
    $display("fpu_fpipe: ERROR: multiplier shared with fpu_arith in the same cycle");
// synthesis translate_on
reg         m1_v, m2_v, m3_v, m1_s, m2_s, m3_s;
reg  [1:0]  m1_pc, m2_pc, m3_pc, m1_rc, m2_rc, m3_rc;
reg  [7:0]  m1_tag, m2_tag, m3_tag;
reg  signed [19:0] m1_e, m2_e, m3_e;
always @(posedge clk) begin
    p1 <= (xm_use ? xm_a : a_m) * (xm_use ? xm_b : b_m); p2 <= p1; p3 <= p2;
    m1_v <= s0_v && s0_op == 2'd2 && !kl; m2_v <= m1_v && !kl; m3_v <= m2_v && !kl;
    m1_s <= a_s ^ b_s; m2_s <= m1_s; m3_s <= m2_s;
    m1_pc <= s0_pc; m2_pc <= m1_pc; m3_pc <= m2_pc; m1_rc <= s0_rc; m2_rc <= m1_rc; m3_rc <= m2_rc;
    m1_tag <= s0_tag; m2_tag <= m1_tag; m3_tag <= m2_tag;
    m1_e <= $signed({ 5'd0, a_e }) + $signed({ 5'd0, b_e }) - 20'sd16383; m2_e <= m1_e; m3_e <= m2_e;
end
// (s0_v with op 2 goes to the multiplier; the add path's a1 / a2 carry it too, and the rounding stage ignores it)
reg         m4_v, m4_s;
reg  [1:0]  m4_pc, m4_rc;
reg  [7:0]  m4_tag;
reg  signed [19:0] m4_e;
reg  [66:0] m4_m;
always @(posedge clk) begin
    m4_v <= m3_v && !kl; m4_s <= m3_s; m4_pc <= m3_pc; m4_rc <= m3_rc; m4_tag <= m3_tag;
    if (p3[127]) begin m4_m <= { p3[127:62], |p3[61:0] }; m4_e <= m3_e + 20'sd1; end
    else         begin m4_m <= { p3[126:61], |p3[60:0] }; m4_e <= m3_e; end
end

// ---------------------------------------------------------------- 5: rounding, first half (S_RND)
// (the issuer never lets an add and a multiply arrive here in the same cycle)
wire        ad_v   = a2_v && !a2_mul;
wire        r_v    = ad_v | m4_v;
wire        r_zero = ad_v && a2_zero;
wire        r_s    = m4_v ? m4_s : a2_s;
wire [1:0]  r_pc   = m4_v ? m4_pc : a2_pc, r_rc = m4_v ? m4_rc : a2_rc;
wire [7:0]  r_tag  = m4_v ? m4_tag : a2_tag;
wire signed [19:0] r_e = m4_v ? m4_e : a2_e;
wire [66:0] r_m    = m4_v ? m4_m : a2_m;
// synthesis translate_off
always @(posedge clk) if (ad_v && m4_v) $display("fpu_fpipe: ERROR: an add issued 2 cycles after a multiply - one is lost");
// synthesis translate_on
// register results (fmt 0): the kept lsb by precision control; the normal exponent range of the extended format
wire [6:0]  L_c    = (r_pc == 2'b00) ? 7'd43 : (r_pc == 2'b11) ? 7'd3 : 7'd14;
wire signed [19:0] emin_c = 20'sd1, emax_c = 20'sd32766;
wire        tiny_c = r_e < emin_c;
wire [19:0] dsh_w  = emin_c - r_e;
wire [6:0]  dsh    = tiny_c ? ((dsh_w > 20'd67) ? 7'd67 : dsh_w[6:0]) : 7'd0;
wire [66:0] lost_mask = (dsh == 7'd0) ? 67'd0 : ({67{1'b1}} >> (7'd67 - dsh));
reg         q_v, q_zero, q_s, q_tiny;
reg  [1:0]  q_rc;
reg  [7:0]  q_tag;
reg  signed [19:0] q_e;
reg  [6:0]  q_L;
reg  [66:0] q_dm, q_lmask, q_lone;
always @(posedge clk) begin
    q_v <= r_v && !kl; q_zero <= r_zero; q_s <= r_s; q_rc <= r_rc; q_tag <= r_tag; q_e <= r_e;
    q_tiny <= tiny_c; q_L <= L_c;
    q_dm    <= (r_m >> dsh) | { 66'd0, |(r_m & lost_mask) };
    q_lmask <= {67{1'b1}} << L_c;
    q_lone  <= 67'd1 << L_c;
end

// ---------------------------------------------------------------- 6: rounding (S_RND2), masked exceptions
wire        rbit    = |(q_dm & (q_lone >> 1));
wire        sbit    = |(q_dm & (~q_lmask >> 1));
wire        lsb     = |(q_dm & q_lone);
wire        inexact = rbit | sbit;
reg         inc;
always @* begin
    case (q_rc)
        2'b00:   inc = rbit & (sbit | lsb);
        2'b01:   inc = inexact & q_s;
        2'b10:   inc = inexact & !q_s;
        default: inc = 1'b0;
    endcase
end
wire [67:0] rounded = { 1'b0, q_dm & q_lmask } + (inc ? { 1'b0, q_lone } : 68'd0);
wire        rcarry  = rounded[67];
wire [66:0] rmant   = rcarry ? rounded[67:1] : rounded[66:0];
wire signed [19:0] emin = 20'sd1, emax = 20'sd32766;
wire signed [19:0] rexp = q_tiny ? (rmant[66] ? emin : 20'sd0) : (rcarry ? q_e + 20'sd1 : q_e);
wire        ovf     = !q_tiny && (q_e > emax || (rcarry && q_e == emax));
wire        ovf_inf = (q_rc == 2'b00) || (q_rc == 2'b01 && q_s) || (q_rc == 2'b10 && !q_s);
wire [63:0] rmant_ones = (q_L == 7'd43) ? { 24'hFFFFFF, 40'd0 } :
                         (q_L == 7'd3)  ? 64'hFFFF_FFFF_FFFF_FFFF : { 53'h1F_FFFF_FFFF_FFFF, 11'd0 };
always @(posedge clk) begin
    out_v <= q_v && !kl; out_tag <= q_tag;
    if (q_zero) begin
        out_r <= { q_rc == 2'b01, 79'd0 }; out_exc <= 6'd0; out_c1 <= 1'b0;
    end else if (ovf) begin                     // masked overflow: infinity or the largest finite of the precision
        out_exc <= 6'b101000; out_c1 <= ovf_inf;
        out_r <= ovf_inf ? { q_s, 15'h7FFF, 64'h8000_0000_0000_0000 } : { q_s, emax[14:0], rmant_ones };
    end else begin
        out_exc <= { inexact, q_tiny && inexact, 4'b0000 }; out_c1 <= inc;
        out_r <= { q_s, rexp[14:0], rmant[66:3] };
    end
end

endmodule
