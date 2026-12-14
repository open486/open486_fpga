// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3_arith: the x87 arithmetic of core 3's FPU (docs/CORE3_FPU.md). One copy of each piece - aligner, adder,
// normalizer, DSP multiplier, divider / square root, rounder - used in two modes:
//   fast: pipelined, an operation may enter every cycle (an adder-path op not 2 cycles after a multiply). The caller
//         only sends what cannot raise a special case here: ADD / SUB / MUL with two normal operands in the safe
//         exponent range and all exceptions masked, CMP / UCMP of normals, CVT, ROUND / RNDINT of a normal whose
//         result is a normal of the format. Results: adder path 4 cycles after in_v, multiplier 6.
//   slow: one operation at a time (in_slow, only with the pipe empty; sbusy until its result is out): everything
//         else, with exactly fpu_arith's rules (special operands, unmasked exceptions, divide, square root, partial
//         remainder, scale, tiny results, memory formats) - the same stages stepped by a small state machine.
// Operands / results: 80-bit register format { sign, exponent[14:0], significand[63:0] }.
//   op 0 ADD 1 SUB 2 MUL 3 DIV 4 SQRT 5 ROUND 6 RNDINT 7 RNDINT_ND 8 SCALE 9 PREM 10 PREM1  (as fpu_arith)
//      11 CMP  compare a with b (FCOM / FTST): out_cc = { C3, C2, C0 }, out_ccw = CC written, out_wr = may pop
//      12 UCMP the same, FUCOM rules (a quiet NaN is no invalid operation)
//      13 CVT  a[63:0] -> extended, exact: fmt[0] = 0: a two's complement integer, exponent a[78:64] (403Eh);
//              fmt[0] = 1: the magnitude a[63:0] with sign a[79] and exponent a[78:64] (denormal m32 / m64)
//      14 FIST round to an integer (RNDINT_ND), then the integer: fmt 0 m16, 1 m32, 2 m64 -> out_r[63:0] two's
//              complement; 3 (FBSTP) out_r[63:0] = the magnitude, out_r[79] = the sign. out_wr = 0: out of range /
//              invalid (out_exc = IE); else out_exc = PE of the rounding, out_c1 its C1
// fmt (ROUND and every result): 0 extended by precision control, 1 single, 2 double (packed in out_r[31:0] /
// [63:0]), 3 extended, 64-bit precision.
module fpu3_arith #(
    parameter TW = 16
) (
    input               clk,
    input               rst_n,
    input               kill,                   // drop everything in flight
    input               kill_slow,              // drop the slow operation (the instruction was aborted)
    input               in_v,
    input               in_slow,
    input       [3:0]   in_op,
    input       [79:0]  in_a,                   // operands of a fast operation
    input       [79:0]  in_b,
    input       [79:0]  in_sa,                  // (timing) operands of a slow one (registers in the caller)
    input       [79:0]  in_sb,
    input       [11:0]  in_cw,                  // the control word's low 12 bits (masks, precision, rounding)
    input       [1:0]   in_fmt,
    input       [1:0]   in_den,                 // { b, a } came from a denormal single / double: DE
    input signed [17:0] in_scale,               // SCALE: the power of two; PREM: n, flags (as fpu_arith)
    input       [TW-1:0] in_tag,
    output              sbusy,                  // a slow operation runs (or is being accepted)
    output              pipe_busy,              // something is in the fast pipe
    output reg          out_v,
    output reg  [TW-1:0] out_tag,
    output reg  [79:0]  out_r,
    output reg          out_wr,
    output reg  [5:0]   out_exc,
    output reg          out_c1,
    output reg  [2:0]   out_cc,
    output reg          out_ccw,
    output      [63:0]  out_q,
    output reg          out_qrnd
);

localparam [3:0] OP_ADD = 4'd0, OP_SUB = 4'd1, OP_MUL = 4'd2, OP_DIV = 4'd3, OP_SQRT = 4'd4, OP_ROUND = 4'd5,
                 OP_RNDINT = 4'd6, OP_RNDINT_ND = 4'd7, OP_SCALE = 4'd8, OP_PREM = 4'd9, OP_PREM1 = 4'd10,
                 OP_CMP = 4'd11, OP_UCMP = 4'd12, OP_CVT = 4'd13, OP_FIST = 4'd14;
localparam [79:0] INDEF = { 1'b1, 15'h7FFF, 64'hC000_0000_0000_0000 };
localparam [2:0] C_ZERO = 3'd0, C_FIN = 3'd1, C_INF = 3'd2, C_QNAN = 3'd3, C_SNAN = 3'd4, C_BAD = 3'd5;

function [2:0] cls(input [79:0] v);
    begin
        if (v[78:64] == 15'h7FFF) begin
            if (!v[63])                  cls = C_BAD;
            else if (v[62:0] == 63'd0)   cls = C_INF;
            else if (v[62])              cls = C_QNAN;
            else                         cls = C_SNAN;
        end else if (v[78:64] == 15'd0)  cls = (v[63:0] == 64'd0) ? C_ZERO : C_FIN;
        else if (!v[63])                 cls = C_BAD;
        else                             cls = C_FIN;
    end
endfunction

// leading zeros of a 67-bit value (67 when zero): 8-bit groups, then the first nonzero group
function [6:0] lzc67(input [66:0] v);
    reg [71:0] w;
    reg [8:0]  nz;
    reg [3:0]  g;
    reg [7:0]  gv;
    reg [2:0]  f;
    integer i, j;
    begin
        w = { v, 5'b0 };
        for (i = 0; i < 9; i = i + 1) nz[i] = |w[71 - 8*i -: 8];
        g = 4'd9;
        for (i = 8; i >= 0; i = i - 1) if (nz[i]) g = i[3:0];
        gv = (g == 4'd9) ? 8'd0 : w[71 - 8*g -: 8];
        f = 3'd7;
        for (j = 0; j < 8; j = j + 1) if (gv[j]) f = 3'd7 - j[2:0];
        lzc67 = (g == 4'd9) ? 7'd67 : { g[3:0], 3'b0 } + { 4'd0, f };
    end
endfunction

wire kl = kill || !rst_n;
wire [79:0] x_a = in_slow ? in_sa : in_a;       // P0's operands
wire [79:0] x_b = in_slow ? in_sb : in_b;

// =============================================================================== P0: the operation entering A1 / M1
// (loaded by the caller for a fast operation, by the slow-mode state machine for its steps)
reg         p_v, p_mul;                         // an adder-path / multiplier-path operation in P0
reg  [3:0]  p_op;
reg  [1:0]  p_fmt, p_pc, p_rc;
reg  [TW-1:0] p_tag;
reg         p_sa, p_sb;                         // signs (b's inverted for SUB)
reg  signed [19:0] p_xa, p_xb;                  // exponents (biased; may be < 1 after normalization)
reg  [63:0] p_na, p_nb;
reg  signed [19:0] p_ed, p_eb;                  // xa - xb, xb - xa
reg         p_bz;                               // b is zero: its aligned value is 0
reg         p_cvt, p_int, p_cmp, p_ucmp, p_rnd; // pass-through kinds (see A1)
reg         p_rndi;                             // RNDINT: round at the integer position
reg         p_slow;                             // a slow-mode step (the result goes back to the state machine)

// =============================================================================== slow-mode state
localparam [4:0] S_IDLE = 5'd0, S_CLS = 5'd1, S_NA = 5'd2, S_NB = 5'd3, S_SP = 5'd4, S_ADD = 5'd5, S_MUL = 5'd6,
                 S_IT = 5'd7, S_IE = 5'd8, S_D1 = 5'd9, S_D2 = 5'd10, S_R = 5'd11, S_OUT = 5'd12, S_PK = 5'd13,
                 S_SPO = 5'd14, S_CMPW = 5'd15, S_INT = 5'd16, S_INTW = 5'd17, S_ADDW = 5'd18, S_MULW = 5'd19,
                 S_PREMA = 5'd20, S_DONE = 5'd21, S_NAW = 5'd22, S_NBW = 5'd23, S_SP0 = 5'd24;
reg  [4:0]  ss;
reg  [2:0]  swt;                                // wait counter (pipe steps)
reg  [3:0]  w_op;
reg  [1:0]  w_fmt, w_den;
reg  [11:0] w_cw;
reg  [TW-1:0] w_tag;
reg  signed [17:0] w_scale;
reg  [79:0] w_ar, w_br;                         // the operands as given (NaN / AR results)
reg  [2:0]  w_ca, w_cb;
reg         w_sa, w_sb;
reg  signed [19:0] w_xa, w_xb;
reg  [63:0] w_na, w_nb;
reg         w_dn;                               // a denormal operand
reg  [5:0]  w_exc;
reg         w_c1, w_wr, w_fist;
reg  [3:0]  w_k;                                // special result kind
reg         w_ks;                               // its sign
reg         w_pe1, w_c11;
reg  [1:0]  w_fist_fmt;
reg         w_useb;                       // FIST: the rounding's PE / C1
assign sbusy = ss != S_IDLE;

wire        w_im = w_cw[0], w_dm = w_cw[1], w_zm = w_cw[2], w_om = w_cw[3], w_um = w_cw[4];
wire [1:0]  w_rc = w_cw[11:10], w_pc = w_cw[9:8];

// =============================================================================== A1: swap, align, compare
wire        a1_swe  = p_ed[19] || p_int;        // xb > xa (FIST: the value is b, shifted to the integer position)
wire        a1_dz   = p_ed == 20'sd0;
wire signed [19:0] a1_amt = a1_swe ? p_eb : p_ed;
wire        a1_big  = a1_amt[19:7] != 13'd0 || a1_amt[6:0] >= 7'd67;
wire [63:0] a1_ym   = a1_swe ? p_na : p_nb;
wire [63:0] a1_xm   = a1_swe ? p_nb : p_na;
wire        a1_yz   = a1_swe ? 1'b0 : p_bz;     // (a zero a is never the larger: slow mode clears p_bz then)
wire [66:0] a1_ybx  = { a1_ym, 3'b000 };
wire [66:0] a1_ysh  = a1_ybx >> a1_amt[6:0];
wire [66:0] a1_lost = ~({67{1'b1}} << a1_amt[6:0]);
wire        a1_stk  = |(a1_ybx & a1_lost);
wire [66:0] a1_yal  = a1_yz ? 67'd0 : a1_big ? { 66'd0, |a1_ym } : (a1_ysh | { 66'd0, a1_stk });
// equal exponents: which significand is larger (two 32-bit compares)
wire        a1_hgt  = p_nb[63:32] > p_na[63:32], a1_heq = p_nb[63:32] == p_na[63:32];
wire        a1_lgt  = p_nb[31:0]  > p_na[31:0],  a1_leq = p_nb[31:0]  == p_na[31:0];
wire        a1_mgt  = a1_hgt || (a1_heq && a1_lgt);
wire        a1_meq  = a1_heq && a1_leq;
// compare (CMP / UCMP of finite nonzero operands): b larger in magnitude, equal
wire        a1_bgt  = a1_swe || (a1_dz && a1_mgt);
wire        a1_eq   = a1_dz && a1_meq;
wire        a1_gt   = (p_sa != p_sb) ? !p_sa : (p_sa ? a1_bgt : (!a1_bgt && !a1_eq));
wire [2:0]  a1_cc   = (p_sa == p_sb && a1_eq) ? 3'b100 : a1_gt ? 3'b000 : 3'b001;
// FIST's integer step: the range of the rounded value (p_xb / p_nb: the value; p_sb: its sign)
wire [14:0] a1_e    = p_xb[14:0];
wire        a1_bcdx = p_nb[63:32] > 32'hDE0B_6B3A || (p_nb[63:32] == 32'hDE0B_6B3A && p_nb[31:0] >= 32'h7640_0000);
wire        a1_one  = p_nb == 64'h8000_0000_0000_0000;
wire        a1_ibad = (a1_e == 15'h7FFF) || (a1_e != 15'd0 && !p_nb[63]) || (a1_e > 15'd16446) ||
                      ((p_fmt == 2'd0) && (a1_e > 15'd16398 || (a1_e == 15'd16398 && !(p_sb && a1_one)))) ||
                      ((p_fmt == 2'd1) && (a1_e > 15'd16414 || (a1_e == 15'd16414 && !(p_sb && a1_one)))) ||
                      ((p_fmt == 2'd2) && (a1_e == 15'd16446 && !(p_sb && a1_one))) ||
                      ((p_fmt == 2'd3) && (a1_e > 15'd16442 || (a1_e == 15'd16442 && a1_bcdx)));
reg         a1_v, a1_s, a1_ys, a1_sub, a1_dzs, a1_ibd, a1_izr, a1_slow;
reg  [3:0]  a1_op;
reg  [1:0]  a1_fmt, a1_pc, a1_rc;
reg  [TW-1:0] a1_tag;
reg  signed [19:0] a1_xe;
reg  [63:0] a1_x;
reg  [66:0] a1_y;
reg  [2:0]  a1_ccr;
reg         a1_cvt, a1_int, a1_cmp, a1_rnd, a1_rndi;
always @(posedge clk) begin
    a1_v <= p_v && !kl;
    a1_op <= p_op; a1_fmt <= p_fmt; a1_pc <= p_pc; a1_rc <= p_rc; a1_tag <= p_tag; a1_slow <= p_slow;
    a1_cvt <= p_cvt; a1_int <= p_int; a1_cmp <= p_cmp | p_ucmp; a1_rnd <= p_rnd; a1_rndi <= p_rndi;
    a1_s   <= a1_swe ? p_sb : p_sa;
    a1_ys  <= a1_swe ? p_sa : p_sb;
    a1_sub <= p_sa != p_sb;
    a1_xe  <= a1_swe ? p_xb : p_xa;
    a1_x   <= a1_xm;
    a1_y   <= a1_yal;
    // equal exponents, b's significand larger: A2 swaps (not when b is a forced zero; FIST: always - the value is y)
    a1_dzs <= a1_dz && a1_mgt && !p_bz && !p_cvt && !p_int;
    a1_ccr <= a1_cc;
    a1_ibd <= a1_ibad;
    a1_izr <= a1_e == 15'd0;
end

// =============================================================================== A2: add / subtract
// (equal exponents with the smaller significand first: swapped here - there was no shift, y holds b's significand)
wire [63:0] a2_xi = a1_dzs ? a1_y[66:3] : a1_x;
wire [66:0] a2_yi = a1_dzs ? { a1_x, 3'b000 } : a1_y;
wire [67:0] a2_xo = { 1'b0, a2_xi, 3'b000 };
wire [67:0] a2_yo = { 1'b0, a2_yi } ^ {68{a1_sub}};
wire [34:0] a2_lo = { 1'b0, a2_xo[33:0] } + { 1'b0, a2_yo[33:0] } + { 34'd0, a1_sub };
(* keep = "true" *) wire [33:0] a2_h0 = a2_xo[67:34] + a2_yo[67:34];
(* keep = "true" *) wire [33:0] a2_h1 = a2_xo[67:34] + a2_yo[67:34] + 34'd1;
wire [67:0] a2_sum = { a2_lo[34] ? a2_h1 : a2_h0, a2_lo[33:0] };
// RNDINT: the kept lsb from the exponent: L = 66 - (xe - 16383)
wire [19:0] a2_li = 20'd16449 - a1_xe;
reg         a2_v, a2_s, a2_slow, a2_ibd, a2_izr;
reg  [3:0]  a2_op;
reg  [1:0]  a2_fmt, a2_rc;
reg  [TW-1:0] a2_tag;
reg  [67:0] a2_m;
reg  signed [19:0] a2_e, a2_e1, a2_e2;
reg  [6:0]  a2_L;
reg  [2:0]  a2_cc;
reg         a2_cvt, a2_int, a2_cmp;
reg  [7:0]  a2_q0, a2_q1;                       // packed exponents for xe / xe + 1: single (xe - 16256 mod 256)
reg  [10:0] a2_d0, a2_d1;                       //   and double (xe - 15360 mod 2048)
always @(posedge clk) begin
    a2_v <= a1_v && !kl;
    a2_op <= a1_op; a2_fmt <= a1_fmt; a2_rc <= a1_rc; a2_tag <= a1_tag; a2_slow <= a1_slow;
    a2_cvt <= a1_cvt; a2_int <= a1_int; a2_cmp <= a1_cmp; a2_cc <= a1_ccr; a2_ibd <= a1_ibd; a2_izr <= a1_izr;
    a2_s  <= a1_dzs ? a1_ys : a1_s;
    a2_m  <= a2_sum;
    a2_e  <= a1_xe;
    a2_e1 <= a1_xe + 20'sd1;
    a2_e2 <= a1_xe + 20'sd2;
    // the kept lsb: RNDINT from the exponent, else the format / precision control
    a2_L  <= a1_rndi ? a2_li[6:0] :
             (a1_fmt == 2'd1) ? 7'd43 : (a1_fmt == 2'd2) ? 7'd14 : (a1_fmt == 2'd3) ? 7'd3 :
             (a1_pc == 2'b00) ? 7'd43 : (a1_pc == 2'b11) ? 7'd3 : 7'd14;
    a2_q0 <= a1_xe[7:0] + 8'd128;  a2_q1 <= a1_xe[7:0] + 8'd129;
    a2_d0 <= a1_xe[10:0] + 11'd1024; a2_d1 <= a1_xe[10:0] + 11'd1025;
end


// =============================================================================== A3: normalize
wire        a3_hi   = a2_m[67] && !a2_cvt;
wire [66:0] a3_in   = a2_m[66:0];
wire [6:0]  a3_z    = lzc67(a3_in);
wire [66:0] a3_sh   = a3_in << a3_z;
wire        a3_zero = a2_cvt ? (a3_in == 67'd0) : (a2_m == 68'd0);
reg         a3_v, a3_s, a3_zr, a3_slow, a3_ibd, a3_izr, a3_cmp, a3_int;
reg  [3:0]  a3_op;
reg  [1:0]  a3_fmt, a3_rc;
reg  [TW-1:0] a3_tag;
reg  [66:0] a3_m, a3_lmask, a3_lone;
reg  signed [19:0] a3_e, a3_e1;
reg  [2:0]  a3_cc;
reg  [7:0]  a3_q0, a3_q1;
reg  [10:0] a3_d0, a3_d1;
reg         a3_cvt;
reg  [63:0] a3_raw;                             // FIST: the integer (A2's sum, unnormalized)
always @(posedge clk) begin
    a3_v <= a2_v && !kl;
    a3_op <= a2_op; a3_fmt <= a2_fmt; a3_rc <= a2_rc; a3_tag <= a2_tag; a3_slow <= a2_slow; a3_cmp <= a2_cmp;
    a3_int <= a2_int; a3_cc <= a2_cc; a3_ibd <= a2_ibd; a3_izr <= a2_izr;
    a3_q0 <= a2_q0; a3_q1 <= a2_q1; a3_d0 <= a2_d0; a3_d1 <= a2_d1; a3_cvt <= a2_cvt;
    a3_s   <= a2_s;
    a3_zr  <= a3_zero;
    a3_raw <= a2_m[66:3];
    if (a3_hi) begin
        a3_m <= a2_m[67:1] | { 66'd0, a2_m[0] }; a3_e <= a2_e1; a3_e1 <= a2_e2;
    end else begin
        a3_m <= a3_sh; a3_e <= a2_e - $signed({ 13'd0, a3_z }); a3_e1 <= a2_e1 - $signed({ 13'd0, a3_z });
    end
    a3_lmask <= {67{1'b1}} << a2_L;
    a3_lone  <= 67'd1 << a2_L;
end

// =============================================================================== M1-M5: the multiplier
// A = a3:a2:a1:a0 (13 / 17 / 17 / 17 bits), B = b2:b1:b0 (16 / 24 / 24 bits). Row i = a_i * B by a chain of three
// DSPs: P_i0 = a_i b0, P_i1 = a_i b1 + (P_i0 >> 24), P_i2 = a_i b2 + (P_i1 >> 24); the low 24 bits of P_i0 / P_i1 are
// final. Rows at 2^0, 2^17, 2^34, 2^51 are added in M4 (4:2 compression, low 64 bits) and M5 (high 64 bits).
reg         m1_v, m2_v, m3_v, m4_v, m5_v, m1_s, m2_s, m3_s, m4_s, m5_s;
reg         m1_slow, m2_slow, m3_slow, m4_slow, m5_slow;
reg  [1:0]  m1_fmt, m2_fmt, m3_fmt, m4_fmt, m5_fmt, m1_rc, m2_rc, m3_rc, m4_rc, m5_rc, m1_pc, m2_pc, m3_pc, m4_pc;
reg  [TW-1:0] m1_tag, m2_tag, m3_tag, m4_tag, m5_tag;
reg  signed [19:0] m1_e, m2_e, m3_e, m4_e, m4_e1, m4_e2;
(* use_dsp = "yes" *) reg [40:0] m1_p0 [0:3];
(* use_dsp = "yes" *) reg [41:0] m2_p1 [0:3];
(* use_dsp = "yes" *) reg [34:0] m3_p2 [0:3];
reg  [16:0] m1_a [0:3];
reg  [16:0] m2_a [0:3];
reg  [23:0] m1_b1;
reg  [15:0] m1_b2, m2_b2;
reg  [23:0] m2_l0 [0:3];                        // P_i0's final low bits
reg  [23:0] m3_l0 [0:3];
reg  [23:0] m3_l1 [0:3];
wire [16:0] p_ai [0:3];
assign p_ai[0] = p_na[16:0]; assign p_ai[1] = p_na[33:17]; assign p_ai[2] = p_na[50:34]; assign p_ai[3] = { 4'd0, p_na[63:51] };
integer mi;
always @(posedge clk) begin
    for (mi = 0; mi < 4; mi = mi + 1) begin
        m1_p0[mi] <= p_ai[mi] * p_nb[23:0];
        m1_a[mi]  <= p_ai[mi];
        m2_p1[mi] <= m1_a[mi] * m1_b1 + { 25'd0, m1_p0[mi][40:24] };
        m2_a[mi]  <= m1_a[mi];
        m2_l0[mi] <= m1_p0[mi][23:0];
        m3_p2[mi] <= m2_a[mi] * m2_b2 + { 17'd0, m2_p1[mi][41:24] };
        m3_l0[mi] <= m2_l0[mi];
        m3_l1[mi] <= m2_p1[mi][23:0];
    end
    m1_b1 <= p_nb[47:24]; m1_b2 <= p_nb[63:48]; m2_b2 <= m1_b2;
end
always @(posedge clk) begin
    m1_v <= p_mul && !kl; m2_v <= m1_v && !kl; m3_v <= m2_v && !kl; m4_v <= m3_v && !kl; m5_v <= m4_v && !kl;
    m1_s <= p_sa ^ p_sb; m2_s <= m1_s; m3_s <= m2_s; m4_s <= m3_s; m5_s <= m4_s;
    m1_slow <= p_slow; m2_slow <= m1_slow; m3_slow <= m2_slow; m4_slow <= m3_slow; m5_slow <= m4_slow;
    m1_fmt <= p_fmt; m2_fmt <= m1_fmt; m3_fmt <= m2_fmt; m4_fmt <= m3_fmt; m5_fmt <= m4_fmt;
    m1_rc <= p_rc; m2_rc <= m1_rc; m3_rc <= m2_rc; m4_rc <= m3_rc; m5_rc <= m4_rc;
    m1_pc <= p_pc; m2_pc <= m1_pc; m3_pc <= m2_pc; m4_pc <= m3_pc;
    m1_tag <= p_tag; m2_tag <= m1_tag; m3_tag <= m2_tag; m4_tag <= m3_tag; m5_tag <= m4_tag;
    m1_e <= p_xa + p_xb - 20'sd16383; m2_e <= m1_e; m3_e <= m2_e;
    m4_e <= m3_e; m4_e1 <= m3_e + 20'sd1; m4_e2 <= m3_e + 20'sd2;
end
// the four rows (81 bits each) at their weights, 4:2 compressed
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
// M4: the low 64 bits (carry-select halves): carry into bit 64, P[63:61], sticky = P[60:0] != 0 (zero test of a sum
// without its carries: s + c = 0 mod 2^61 iff (s_i ^ c_i) == (s_{i-1} | c_{i-1}) for every bit)
wire [32:0] m4_lo  = { 1'b0, cs2_s[31:0] } + { 1'b0, cs2_c[31:0] };
(* keep = "true" *) wire [32:0] m4_h0  = { 1'b0, cs2_s[63:32] } + { 1'b0, cs2_c[63:32] };
(* keep = "true" *) wire [32:0] m4_h1  = { 1'b0, cs2_s[63:32] } + { 1'b0, cs2_c[63:32] } + 33'd1;
wire [32:0] m4_hs  = m4_lo[32] ? m4_h1 : m4_h0;
wire [60:0] m4_zt  = (cs2_s[60:0] ^ cs2_c[60:0]) ~^ { cs2_s[59:0] | cs2_c[59:0], 1'b0 };
reg  [63:0] m4_sv, m4_c;
reg         m4_cy, m4_stk;
reg  [2:0]  m4_p;
always @(posedge clk) begin
    m4_sv <= cs2_s[127:64]; m4_c <= cs2_c[127:64];
    m4_cy <= m4_hs[32]; m4_p <= m4_hs[31:29]; m4_stk <= !(&m4_zt);
end
// M5: the high 64 bits + carry, 1-bit normalization
wire [32:0] m5_lo = { 1'b0, m4_sv[31:0] } + { 1'b0, m4_c[31:0] } + { 32'd0, m4_cy };
(* keep = "true" *) wire [31:0] m5_h0 = m4_sv[63:32] + m4_c[63:32];
(* keep = "true" *) wire [31:0] m5_h1 = m4_sv[63:32] + m4_c[63:32] + 32'd1;
wire [63:0] m5_p  = { m5_lo[32] ? m5_h1 : m5_h0, m5_lo[31:0] };   // P[127:64]
reg  [66:0] m5_m, m5_lmask, m5_lone;
reg  signed [19:0] m5_ee, m5_ee1;
always @(posedge clk) begin
    if (m5_p[63]) begin m5_m <= { m5_p, m4_p[2:1], m4_p[0] | m4_stk }; m5_ee <= m4_e1; m5_ee1 <= m4_e2; end
    else          begin m5_m <= { m5_p[62:0], m4_p, m4_stk };                       m5_ee <= m4_e;  m5_ee1 <= m4_e1; end
    m5_lmask <= {67{1'b1}} << ((m4_fmt == 2'd1) ? 7'd43 : (m4_fmt == 2'd2) ? 7'd14 : (m4_fmt == 2'd3) ? 7'd3 :
                               (m4_pc == 2'b00) ? 7'd43 : (m4_pc == 2'b11) ? 7'd3 : 7'd14);
    m5_lone  <= 67'd1 << ((m4_fmt == 2'd1) ? 7'd43 : (m4_fmt == 2'd2) ? 7'd14 : (m4_fmt == 2'd3) ? 7'd3 :
                          (m4_pc == 2'b00) ? 7'd43 : (m4_pc == 2'b11) ? 7'd3 : 7'd14);
end
// (m5_m: P[127] set: { P[127:62], P[61] | sticky } - the bit below P[62] is m4_p[0] = P[61]; else { P[126:61], sticky })

// =============================================================================== slow mode: D1 / D2 (denormalize)
reg         sr_s;                               // the value to round: sign, exponent, significand (67 bits)
reg  signed [19:0] sr_e;
reg  [66:0] sr_m;
reg         d1_tiny, d1_uwrap, d1_ovf0, d1_eqx, d1_owr0, d1_oweq;
reg  [6:0]  d1_L, d1_dsh;
reg  signed [19:0] d1_emin, d1_emax, d1_e1, d1_eo0, d1_eo1, d1_eu0, d1_eu1;
reg  [66:0] d2_m, d2_lmask, d2_lone;
wire signed [19:0] sr_ue = sr_e - 20'sd16383;
reg  [6:0]  dL_c;
reg  signed [19:0] demin_c, demax_c;
always @* begin
    if (w_op == OP_RNDINT || w_op == OP_RNDINT_ND || w_op == OP_FIST) begin
        dL_c = 7'd66 - sr_ue[6:0]; demin_c = -20'sd100000; demax_c = 20'sd32766;
    end else case (w_fmt)
        2'd1:    begin dL_c = 7'd43; demin_c = 20'sd16257; demax_c = 20'sd16510; end
        2'd2:    begin dL_c = 7'd14; demin_c = 20'sd15361; demax_c = 20'sd17406; end
        2'd3:    begin dL_c = 7'd3;  demin_c = 20'sd1;     demax_c = 20'sd32766; end
        default: begin dL_c = (w_pc == 2'b00) ? 7'd43 : (w_pc == 2'b11) ? 7'd3 : 7'd14;
                       demin_c = 20'sd1; demax_c = 20'sd32766; end
    endcase
end
wire signed [19:0] d_dw = demin_c - sr_e;
always @(posedge clk) begin
    if (ss == S_D1) begin
        d1_L <= dL_c; d1_emin <= demin_c; d1_emax <= demax_c;
        d1_tiny  <= sr_e < demin_c;
        d1_uwrap <= !w_um && (w_fmt == 2'd0 || w_fmt == 2'd3) && (sr_e + 20'sd24576 < 20'sd1);
        d1_dsh   <= (sr_e < demin_c && w_um) ? ((d_dw > 20'sd67) ? 7'd67 : d_dw[6:0]) : 7'd0;
        d1_e1  <= sr_e + 20'sd1;
        d1_ovf0 <= sr_e > demax_c;
        d1_eqx  <= sr_e == demax_c;
        d1_owr0 <= (sr_e - 20'sd24576) > demax_c;
        d1_oweq <= (sr_e - 20'sd24576) == demax_c;
        d1_eo0 <= sr_e - 20'sd24576; d1_eo1 <= sr_e + 20'sd1 - 20'sd24576;
        d1_eu0 <= sr_e + 20'sd24576; d1_eu1 <= sr_e + 20'sd1 + 20'sd24576;
    end
    if (ss == S_D2) begin
        d2_m <= (sr_m >> d1_dsh) | { 66'd0, |(sr_m & ~({67{1'b1}} << d1_dsh)) };
        d2_lmask <= {67{1'b1}} << d1_L;
        d2_lone  <= 67'd1 << d1_L;
    end
end

// =============================================================================== R: rounding
// inputs: the adder path (A3), the multiplier (M5), or slow mode (D2)
reg         r_slow;                             // (timing) ss == S_R, registered (set in S_D2)
wire        r_mul  = m5_v && !r_slow;
wire [66:0] r_m    = r_slow ? d2_m : r_mul ? m5_m : a3_m;
wire [66:0] r_lmk  = r_slow ? d2_lmask : r_mul ? m5_lmask : a3_lmask;
wire [66:0] r_lon  = r_slow ? d2_lone : r_mul ? m5_lone : a3_lone;
wire        r_s    = r_slow ? sr_s : r_mul ? m5_s : a3_s;
wire [1:0]  r_rc   = r_slow ? w_rc : r_mul ? m5_rc : a3_rc;
wire signed [19:0] r_e  = r_mul ? m5_ee : a3_e;
wire signed [19:0] r_e1 = r_mul ? m5_ee1 : a3_e1;
wire [1:0]  r_fmt  = r_mul ? m5_fmt : a3_fmt;
wire        r_rb   = |(r_m & (r_lon >> 1));
wire        r_sb   = |(r_m & (~r_lmk >> 1));
wire        r_lb   = |(r_m & r_lon);
wire        r_inx  = r_rb | r_sb;
wire        r_inc  = (r_rc == 2'b00) ? (r_rb & (r_sb | r_lb)) : (r_rc == 2'b01) ? (r_inx & r_s) :
                     (r_rc == 2'b10) ? (r_inx & !r_s) : 1'b0;
wire [66:0] r_mo   = r_m | ~r_lmk;              // the dropped bits forced to 1: + 1 carries into the kept lsb
reg  [66:0] r_pa;                               // prefix AND: r_pa[i] = &r_mo[i-1:0] (8-bit blocks: shallow)
reg  [8:0]  r_bk, r_bp;                         // block ANDs, the AND of all blocks below
integer ri, rj;
always @* begin
    for (rj = 0; rj < 9; rj = rj + 1) begin
        r_bk[rj] = 1'b1;
        for (ri = 0; ri < 8; ri = ri + 1) if (8*rj + ri < 67) r_bk[rj] = r_bk[rj] & r_mo[8*rj + ri];
    end
    r_bp[0] = 1'b1;
    for (rj = 1; rj < 9; rj = rj + 1) r_bp[rj] = r_bp[rj-1] & r_bk[rj-1];
    for (ri = 0; ri < 67; ri = ri + 1) begin
        r_pa[ri] = r_bp[ri / 8];
        for (rj = 8 * (ri / 8); rj < ri; rj = rj + 1) r_pa[ri] = r_pa[ri] & r_mo[rj];
    end
end
wire        r_all  = r_pa[66] & r_mo[66];
wire [66:0] r_up   = (r_mo ^ r_pa) & r_lmk;     // r_mo + 1, the dropped bits cleared
wire        r_cy   = r_inc & r_all;
wire [66:0] r_rnd  = r_cy ? { 1'b1, 66'd0 } : r_inc ? r_up : (r_m & r_lmk);
// fast results (fmt 0 / 3, or a packed single / double in range): overflow -> infinity / the largest finite
wire        r_ovf  = (r_fmt == 2'd0 || r_fmt == 2'd3) && (r_e > 20'sd32766 || (r_cy && r_e == 20'sd32766));
wire        r_oinf = (r_rc == 2'b00) || (r_rc == 2'b01 && r_s) || (r_rc == 2'b10 && !r_s);
wire [63:0] r_ones = (r_fmt == 2'd3 || (r_fmt == 2'd0 && r_lon[3])) ? 64'hFFFF_FFFF_FFFF_FFFF :
                     r_lon[43] ? { 24'hFFFFFF, 40'd0 } : { 53'h1F_FFFF_FFFF_FFFF, 11'd0 };
wire [14:0] r_xe   = r_cy ? r_e1[14:0] : r_e[14:0];
wire [7:0]  r_x32  = r_cy ? a3_q1 : a3_q0;
wire [10:0] r_x64  = r_cy ? a3_d1 : a3_d0;
reg  [79:0] r_fv;
always @* begin
    if (a3_zr && !r_mul)  r_fv = { (a3_rc == 2'b01) && !a3_cvt, 79'd0 };     // exact zero (CVT: +0)
    else if (r_ovf)       r_fv = r_oinf ? { r_s, 15'h7FFF, 64'h8000_0000_0000_0000 } : { r_s, 15'h7FFE, r_ones };
    else if (r_fmt == 2'd1) r_fv = { 48'd0, r_s, r_x32, r_rnd[65:43] };
    else if (r_fmt == 2'd2) r_fv = { 16'd0, r_s, r_x64, r_rnd[65:14] };
    else                  r_fv = { r_s, r_xe, r_rnd[66:3] };
end
// slow mode: registered for OUT
reg  [66:0] rs_m;
reg         rs_cy, rs_inc, rs_inx;
always @(posedge clk) if (ss == S_R) begin rs_m <= r_rnd; rs_cy <= r_cy; rs_inc <= r_inc; rs_inx <= r_inx; end

// =============================================================================== DV: divide / square root / partial remainder
reg  [69:0] dv_rem;
reg  [67:0] dv_q;
reg  [65:0] dv_rad;                             // the radicand's significant bits, 2 per step from the top
reg  [6:0]  dv_it;
wire        dv_sq   = w_op == OP_SQRT;
wire [69:0] dv_mn   = dv_sq ? { dv_rem[67:0], dv_rad[65:64] } : { 5'd0, dv_rem[64:0] };
wire [69:0] dv_sb   = dv_sq ? { dv_q[67:0], 2'b01 } : { 6'd0, w_nb };
wire [35:0] dv_lo   = { 1'b0, dv_mn[34:0] } + { 1'b0, ~dv_sb[34:0] } + 36'd1;
(* keep = "true" *) wire [35:0] dv_h0   = { 1'b0, dv_mn[69:35] } + { 1'b0, ~dv_sb[69:35] };
(* keep = "true" *) wire [35:0] dv_h1   = { 1'b0, dv_mn[69:35] } + { 1'b0, ~dv_sb[69:35] } + 36'd1;
wire [35:0] dv_hs   = dv_lo[35] ? dv_h1 : dv_h0;
wire        dv_ge   = dv_hs[35];                // no borrow: minuend >= subtrahend
wire [69:0] dv_df   = { dv_hs[34:0], dv_lo[34:0] };
assign out_q = dv_q[63:0];

// =============================================================================== slow-mode state machine
// classification of the inputs (registered at the start)
wire [2:0]  in_ca = cls(in_sa), in_cb = cls(in_sb);
// (latency) a slow request the fast pipe can do exactly - all exceptions masked, normal operands in the fast range -
// goes through it (its result comes out with the caller's tag, 4 / 6 cycles): add / subtract / multiply, ROUND (a
// result in the format's normal range), RNDINT / RNDINT_ND (1 <= |a| < 2^63)
wire [14:0] in_ea = in_sa[78:64], in_eb = in_sb[78:64];
wire        in_na = in_sa[63] && in_ea >= 15'h2000 && in_ea <= 15'h5FFF;
wire        in_nb = in_sb[63] && in_eb >= 15'h2000 && in_eb <= 15'h5FFF;
wire        in_qf = in_slow && in_cw[5:0] == 6'h3F && in_den == 2'b00 &&
                    (((in_op == OP_ADD || in_op == OP_SUB || in_op == OP_MUL) && in_na && in_nb && (in_fmt == 2'd0 || in_fmt == 2'd3)) ||
                     (in_op == OP_ROUND && in_sa[63] && ((in_fmt == 2'd1) ? (in_ea >= 15'h3F81 && in_ea <= 15'h407D) :
                                                       (in_fmt == 2'd2) ? (in_ea >= 15'h3C01 && in_ea <= 15'h43FD) : in_na)) ||
                     ((in_op == OP_RNDINT || in_op == OP_RNDINT_ND) && in_sa[63] && in_ea >= 15'h3FFF && in_ea <= 15'h403D));
reg  [79:0] o_r;                                // OUT's value (extended layout), PK's input
reg         o_wr, o_c1;
reg  [5:0]  o_exc;
localparam [3:0] K_IND = 4'd0, K_NA = 4'd1, K_NB = 4'd2, K_INF = 4'd3, K_ZERO = 4'd4, K_ONE = 4'd5, K_AR = 4'd6,
                 K_RND = 4'd7, K_CMP = 4'd8;
// the special-case decision (S_SP), from the registered classes
reg  [3:0]  sp_k;                               // result kind, or 15 = arithmetic path
reg         sp_ks, sp_wr, sp_c1;
reg  [5:0]  sp_exc;
reg  [2:0]  sp_cc;
reg         sp_ccw;
// (timing) the significand compares of S_SP from halves registered a cycle before (S_NB / S_NBW leave w_na / w_nb
// final at least a cycle before S_SP)
reg         h_ngt, h_neq, l_ngt, l_neq, h_mgt, h_meq, l_mgt;
always @(posedge clk) begin
    h_ngt <= w_ar[62:32] > w_br[62:32]; h_neq <= w_ar[62:32] == w_br[62:32];
    l_ngt <= w_ar[31:0] > w_br[31:0];   l_neq <= w_ar[31:0] == w_br[31:0];
    h_mgt <= w_na[63:32] > w_nb[63:32]; h_meq <= w_na[63:32] == w_nb[63:32];
    l_mgt <= w_na[31:0] > w_nb[31:0];
end
wire        c_ngt = h_ngt || (h_neq && l_ngt), c_neq = h_neq && l_neq;
wire        c_mgt = h_mgt || (h_meq && l_mgt);
wire        w_nana = w_ca == C_SNAN || w_ca == C_QNAN, w_nanb = w_cb == C_SNAN || w_cb == C_QNAN;
always @* begin
    sp_k = 4'd15; sp_ks = 1'b0; sp_wr = 1'b1; sp_c1 = 1'b0; sp_exc = 6'd0; sp_cc = 3'b111; sp_ccw = 1'b0;
    if (w_op == OP_CMP || w_op == OP_UCMP) begin
        if (w_ca == C_BAD || w_cb == C_BAD || ((w_op == OP_CMP) ? (w_nana || w_nanb) : (w_ca == C_SNAN || w_cb == C_SNAN))) begin
            sp_k = K_CMP; sp_exc[0] = 1'b1; sp_ccw = 1'b1; sp_wr = w_im;
        end else if (w_nana || w_nanb) begin
            sp_k = K_CMP; sp_ccw = 1'b1;
        end else if (w_dn && !w_dm) begin
            sp_k = K_CMP; sp_exc[1] = 1'b1; sp_wr = 1'b0;
        end else begin
            sp_exc[1] = w_dn; sp_ccw = 1'b1;
            if (w_ca == C_INF || w_cb == C_INF || w_ca == C_ZERO || w_cb == C_ZERO) begin
                sp_k = K_CMP;
                // infinities / zeros: by class and sign (an infinity is larger than any finite value)
                if (w_ca == C_ZERO && w_cb == C_ZERO)            sp_cc = 3'b100;
                else if (w_ca == C_INF && w_cb == C_INF && w_sa == w_sb) sp_cc = 3'b100;
                else if (w_ca == C_ZERO && w_cb != C_INF)        sp_cc = w_sb ? 3'b000 : 3'b001;
                else if (w_cb == C_ZERO && w_ca != C_INF)        sp_cc = w_sa ? 3'b001 : 3'b000;
                else if (w_ca == C_INF)                          sp_cc = w_sa ? 3'b001 : 3'b000;
                else                                             sp_cc = w_sb ? 3'b000 : 3'b001;
            end
        end
    end else if (w_ca == C_BAD || w_cb == C_BAD) begin
        sp_exc[0] = 1'b1; sp_k = K_IND; sp_wr = w_im;
    end else if (w_nana || w_nanb) begin
        sp_exc[0] = w_ca == C_SNAN || w_cb == C_SNAN;
        sp_wr = w_im || !(w_ca == C_SNAN || w_cb == C_SNAN);
        if (w_nana && w_nanb) sp_k = (c_ngt || (c_neq && !w_ar[79])) ? K_NA : K_NB;
        else if (w_nana) sp_k = K_NA;
        else             sp_k = K_NB;
    end else if ((w_op <= OP_SUB && w_ca == C_INF && w_cb == C_INF && w_sa != w_sb) ||
                 (w_op == OP_MUL && ((w_ca == C_INF && w_cb == C_ZERO) || (w_ca == C_ZERO && w_cb == C_INF))) ||
                 (w_op == OP_DIV && ((w_ca == C_INF && w_cb == C_INF) || (w_ca == C_ZERO && w_cb == C_ZERO))) ||
                 (w_op == OP_SQRT && w_sa && w_ca != C_ZERO)) begin
        sp_exc[0] = 1'b1; sp_k = K_IND; sp_wr = w_im;
    end else if (w_op == OP_DIV && w_cb == C_ZERO && w_ca == C_FIN) begin
        sp_exc[2] = 1'b1; sp_wr = w_zm; sp_k = K_INF; sp_ks = w_sa ^ w_sb;
    end else if (w_dn && !w_dm) begin
        sp_exc[1] = 1'b1; sp_wr = 1'b0; sp_k = K_AR;
    end else begin
        sp_exc[1] = w_dn;
        case (w_op)
        OP_ADD, OP_SUB:
            if (w_ca == C_INF)      begin sp_k = K_INF; sp_ks = w_sa; end
            else if (w_cb == C_INF) begin sp_k = K_INF; sp_ks = w_sb; end
            else if (w_ca == C_ZERO && w_cb == C_ZERO) begin sp_k = K_ZERO; sp_ks = (w_sa == w_sb) ? w_sa : (w_rc == 2'b01); end
        OP_MUL:
            if (w_ca == C_INF || w_cb == C_INF)        begin sp_k = K_INF; sp_ks = w_sa ^ w_sb; end
            else if (w_ca == C_ZERO || w_cb == C_ZERO) begin sp_k = K_ZERO; sp_ks = w_sa ^ w_sb; end
        OP_DIV:
            if (w_ca == C_INF)       begin sp_k = K_INF; sp_ks = w_sa ^ w_sb; end
            else if (w_cb == C_INF)  begin sp_k = K_ZERO; sp_ks = w_sa ^ w_sb; end
            else if (w_cb == C_ZERO) begin sp_exc[2] = 1'b1; sp_wr = w_zm; sp_k = K_INF; sp_ks = w_sa ^ w_sb; end
            else if (w_ca == C_ZERO) begin sp_k = K_ZERO; sp_ks = w_sa ^ w_sb; end
        OP_ROUND, OP_SCALE, OP_SQRT:
            if (w_ca == C_INF || w_ca == C_ZERO) sp_k = K_AR;
        OP_RNDINT, OP_RNDINT_ND, OP_FIST:
            if (w_ca == C_INF || w_ca == C_ZERO || w_xa >= 20'sd16383 + 20'sd63) sp_k = K_AR;
            else if (w_xa < 20'sd16383) begin
                sp_exc[5] = 1'b1;
                if ((w_rc == 2'b00 && w_xa == 20'sd16382 && w_na != 64'h8000_0000_0000_0000) ||
                    (w_rc == 2'b01 && w_sa) || (w_rc == 2'b10 && !w_sa)) begin
                    sp_k = K_ONE; sp_ks = w_sa; sp_c1 = 1'b1;
                end else begin
                    sp_k = K_ZERO; sp_ks = w_sa;
                end
            end
        OP_PREM, OP_PREM1:
            if (w_scale[8] && !c_mgt) sp_k = K_AR;
        default: ;
        endcase
    end
end
// (the arithmetic of a special operand stops here; w_k / w_ks / w_exc / w_wr hold the outcome)

// the slow value of a special result, in the extended layout
function [79:0] kval(input [3:0] k, input sg);
    case (k)
    K_IND:  kval = INDEF;
    K_NA:   kval = { w_ar[79:63], 1'b1, w_ar[61:0] };
    K_NB:   kval = { w_br[79:63], 1'b1, w_br[61:0] };
    K_INF:  kval = { sg, 15'h7FFF, 64'h8000_0000_0000_0000 };
    K_ZERO: kval = { sg, 79'd0 };
    K_ONE:  kval = { sg, 15'h3FFF, 64'h8000_0000_0000_0000 };
    default: kval = w_ar;                       // K_AR
    endcase
endfunction

// OUT: the rounded slow result (as fpu_arith's S_RND2 + its result kinds)
reg  [79:0] ov_r;
reg  [5:0]  ov_x;
reg         ov_c1, ov_wr;
always @* begin : out_blk
    reg dnm, ovf, oinf, owrap;
    reg signed [19:0] rexp;
    reg [63:0] ones;
    dnm  = d1_tiny && w_um;
    rexp = dnm ? (rs_m[66] ? d1_emin : 20'sd0) : (rs_cy ? d1_e1 : sr_e);
    ovf  = !dnm && (d1_ovf0 || (rs_cy && d1_eqx));
    oinf = (w_rc == 2'b00) || (w_rc == 2'b01 && sr_s) || (w_rc == 2'b10 && !sr_s);
    ones = (d1_L == 7'd43) ? { 24'hFFFFFF, 40'd0 } : (d1_L == 7'd3) ? 64'hFFFF_FFFF_FFFF_FFFF : { 53'h1F_FFFF_FFFF_FFFF, 11'd0 };
    owrap = (w_fmt == 2'd0 || w_fmt == 2'd3) && (d1_owr0 || (rs_cy && d1_oweq));
    ov_x = w_exc; ov_c1 = rs_inc; ov_wr = w_wr;
    ov_x[5] = rs_inx;
    ov_r = { sr_s, rexp[14:0], rs_m[66:3] };
    if (ovf) begin
        ov_x[3] = 1'b1;
        if (owrap && !w_om) begin
            ov_x[5] = 1'b1; ov_c1 = 1'b1; ov_r = { sr_s, 15'h7FFF, 64'h8000_0000_0000_0000 };
        end else if (w_om) begin
            ov_x[5] = 1'b1; ov_c1 = oinf;
            ov_r = oinf ? { sr_s, 15'h7FFF, 64'h8000_0000_0000_0000 } : { sr_s, d1_emax[14:0], ones };
        end else begin
            ov_r = { sr_s, (rs_cy ? d1_eo1[14:0] : d1_eo0[14:0]), rs_m[66:3] };
            if (w_fmt == 2'd1 || w_fmt == 2'd2) begin ov_wr = 1'b0; ov_x[5] = 1'b0; ov_c1 = 1'b0; end
        end
    end else if (d1_uwrap) begin
        ov_x[4] = 1'b1; ov_x[5] = 1'b1; ov_c1 = 1'b0; ov_r = { sr_s, 79'd0 };
    end else if (d1_tiny && !w_um) begin
        ov_x[4] = 1'b1;
        ov_r = { sr_s, (rs_cy ? d1_eu1[14:0] : d1_eu0[14:0]), rs_m[66:3] };
        if (w_fmt == 2'd1 || w_fmt == 2'd2) begin ov_wr = 1'b0; ov_x[5] = 1'b0; ov_c1 = 1'b0; end
    end else
        ov_x[4] = d1_tiny && rs_inx;
end

// PK: the memory formats from the extended layout (exponent field 0: a denormal of the target, already shifted)
wire [14:0] pk_e  = o_r[78:64];
wire [19:0] pk_t32 = { 5'd0, pk_e } - 20'd16383 + 20'd127;
wire [19:0] pk_t64 = { 5'd0, pk_e } - 20'd16383 + 20'd1023;
wire [79:0] pk_r  = (w_fmt == 2'd1) ?
                    { 48'd0, o_r[79], (pk_e == 15'h7FFF) ? 8'hFF : (pk_e == 15'd0) ? 8'h00 : pk_t32[7:0], o_r[62:40] } :
                    { 16'd0, o_r[79], (pk_e == 15'h7FFF) ? 11'h7FF : (pk_e == 15'd0) ? 11'h000 : pk_t64[10:0], o_r[62:11] };

// the slow state machine
always @(posedge clk) begin
    out_v <= 1'b0;
    p_v <= 1'b0; p_mul <= 1'b0;
    if (kl || kill_slow) begin
        ss <= S_IDLE; r_slow <= 1'b0;
    end else begin
        // ---- fast issue (or the first step of a slow one)
        if (in_v) begin
            p_op <= in_op; p_fmt <= in_fmt; p_pc <= in_cw[9:8]; p_rc <= in_cw[11:10]; p_tag <= in_tag; p_slow <= 1'b0;
            p_cvt <= in_op == OP_CVT; p_int <= 1'b0; p_cmp <= in_op == OP_CMP; p_ucmp <= in_op == OP_UCMP;
            p_rnd <= in_op == OP_ROUND || in_op == OP_RNDINT || in_op == OP_RNDINT_ND;
            p_rndi <= in_op == OP_RNDINT || in_op == OP_RNDINT_ND;
            p_bz <= in_op == OP_ROUND || in_op == OP_RNDINT || in_op == OP_RNDINT_ND || in_op == OP_CVT;
            if (in_op == OP_RNDINT || in_op == OP_RNDINT_ND) p_fmt <= 2'd0;
            if (in_op == OP_CVT) begin
                // x = 0 with the given exponent, y = the integer / magnitude (no shift), subtracted when negative
                p_xa <= { 5'd0, x_a[78:64] }; p_xb <= { 5'd0, x_a[78:64] }; p_ed <= 20'sd0; p_eb <= 20'sd0;
                p_na <= 64'd0; p_nb <= x_a[63:0];
                p_sa <= in_fmt[0] ? x_a[79] : x_a[63];
                p_sb <= in_fmt[0] ? x_a[79] : 1'b0;    // (sa != sb: subtract - the integer's negation)
                p_bz <= 1'b0;
            end else if (in_op == OP_ROUND || in_op == OP_RNDINT || in_op == OP_RNDINT_ND) begin
                p_xa <= { 5'd0, x_a[78:64] }; p_xb <= { 5'd0, x_a[78:64] }; p_ed <= 20'sd0; p_eb <= 20'sd0;
                p_na <= x_a[63:0]; p_nb <= 64'd0; p_sa <= x_a[79]; p_sb <= x_a[79];
            end else begin
                p_xa <= { 5'd0, x_a[78:64] }; p_xb <= { 5'd0, x_b[78:64] };
                p_ed <= $signed({ 5'd0, x_a[78:64] }) - $signed({ 5'd0, x_b[78:64] });
                p_eb <= $signed({ 5'd0, x_b[78:64] }) - $signed({ 5'd0, x_a[78:64] });
                p_na <= x_a[63:0]; p_nb <= x_b[63:0];
                p_sa <= x_a[79]; p_sb <= x_b[79] ^ (in_op == OP_SUB);
            end
            if (!in_slow || in_qf) begin
                p_v <= in_op != OP_MUL; p_mul <= in_op == OP_MUL;
            end
        end
        case (ss)
        S_IDLE: if (in_v && in_slow && !in_qf) begin
            w_op <= in_op; w_cw <= in_cw; w_tag <= in_tag; w_den <= in_den; w_scale <= in_scale;
            w_fmt <= (in_op == OP_RNDINT || in_op == OP_RNDINT_ND || in_op == OP_FIST) ? 2'd0 : (in_op == OP_SCALE) ? 2'd3 : in_fmt;
            w_fist <= in_op == OP_FIST;
            w_ar <= in_sa; w_br <= in_sb;
            w_ca <= in_ca;
            w_cb <= ((in_op >= OP_SQRT && in_op <= OP_PREM1) || in_op == OP_FIST) ? C_ZERO : in_cb;
            w_useb <= in_op < OP_SQRT || in_op == OP_PREM || in_op == OP_PREM1 || in_op == OP_CMP || in_op == OP_UCMP;
            w_sa <= in_sa[79]; w_sb <= in_sb[79] ^ (in_op == OP_SUB);
            w_xa <= (in_sa[78:64] == 15'd0) ? 20'sd1 : $signed({ 5'd0, in_sa[78:64] });
            w_xb <= (in_sb[78:64] == 15'd0) ? ((in_sb[63:0] == 64'd0) ? -20'sd63 : 20'sd1) : $signed({ 5'd0, in_sb[78:64] });
            w_na <= in_sa[63:0]; w_nb <= in_sb[63:0];
            w_dn <= (in_op != OP_ROUND && in_op != OP_RNDINT_ND && in_op != OP_FIST &&
                     ((in_sa[78:64] == 15'd0 && in_sa[63:0] != 64'd0) || in_den[0])) ||
                    ((in_op < OP_SQRT || in_op == OP_CMP || in_op == OP_UCMP) &&
                     ((in_sb[78:64] == 15'd0 && in_sb[63:0] != 64'd0) || in_den[1]));
            w_exc <= 6'd0; w_c1 <= 1'b0; w_wr <= 1'b1;
            out_qrnd <= 1'b0; dv_q <= 68'd0;
            ss <= (in_op == OP_CVT) ? S_ADDW : S_CLS;   // (CVT: already in P0 - just wait for it)
            if (in_op == OP_CVT) begin p_v <= 1'b1; p_slow <= 1'b1; swt <= 3'd3; end
        end
        // operands with an unnormalized significand: normalized through A1-A3 ("x + 0", exponent 1 for a denormal)
        S_CLS: begin
            if (w_ar[78:64] == 15'd0 && w_na != 64'd0 && !w_na[63]) begin
                p_v <= 1'b1; p_slow <= 1'b1; p_op <= OP_ROUND; p_cvt <= 1'b0; p_int <= 1'b0; p_cmp <= 1'b0; p_ucmp <= 1'b0;
                p_rnd <= 1'b1; p_rndi <= 1'b0; p_bz <= 1'b1;
                p_xa <= w_xa; p_xb <= w_xa; p_ed <= 20'sd0; p_eb <= 20'sd0; p_na <= w_na; p_nb <= 64'd0; p_sa <= 1'b0; p_sb <= 1'b0;
                swt <= 3'd3; ss <= S_NAW;
            end else ss <= (w_useb && w_br[78:64] == 15'd0 && w_nb != 64'd0 && !w_nb[63]) ? S_NB : S_SP0;
        end
        S_NAW: if (swt != 3'd0) swt <= swt - 3'd1;
               else begin w_xa <= a3_e; w_na <= a3_m[66:3]; ss <= S_NB; end
        S_NB: begin
            if (w_useb && w_br[78:64] == 15'd0 && w_nb != 64'd0 && !w_nb[63]) begin
                p_v <= 1'b1; p_slow <= 1'b1; p_op <= OP_ROUND; p_cvt <= 1'b0; p_int <= 1'b0; p_cmp <= 1'b0; p_ucmp <= 1'b0;
                p_rnd <= 1'b1; p_rndi <= 1'b0; p_bz <= 1'b1;
                p_xa <= w_xb; p_xb <= w_xb; p_ed <= 20'sd0; p_eb <= 20'sd0; p_na <= w_nb; p_nb <= 64'd0; p_sa <= 1'b0; p_sb <= 1'b0;
                swt <= 3'd3; ss <= S_NBW;
            end else ss <= S_SP0;
        end
        S_NBW: if (swt != 3'd0) swt <= swt - 3'd1;
               else begin w_xb <= a3_e; w_nb <= a3_m[66:3]; ss <= S_NB; end   // (S_NB again: S_SP's compares see it)
        // ---- special operands, or the path
        S_SP0: begin                            // (timing) the decision registered
            w_exc <= sp_exc; w_wr <= sp_wr; w_k <= sp_k; w_ks <= sp_ks; w_c1 <= sp_c1;
            out_cc <= sp_cc; out_ccw <= sp_ccw;
            ss <= (sp_k != 4'd15) ? S_SPO : S_SP;
        end
        S_SP: begin
            case (w_op)
            OP_ADD, OP_SUB, OP_CMP, OP_UCMP: begin
                // the larger magnitude first is A1's job; a zero operand is never shifted in
                p_v <= 1'b1; p_slow <= 1'b1; p_op <= w_op; p_cvt <= 1'b0; p_int <= 1'b0;
                p_cmp <= w_op == OP_CMP; p_ucmp <= w_op == OP_UCMP; p_rnd <= 1'b0; p_rndi <= 1'b0;
                p_fmt <= w_fmt; p_pc <= w_pc; p_rc <= w_rc;
                p_sa <= w_sa; p_sb <= w_sb; p_bz <= w_cb == C_ZERO;
                if (w_ca == C_ZERO) begin       // 0 + b: b first
                    p_xa <= w_xb; p_xb <= w_xb; p_na <= w_nb; p_nb <= 64'd0; p_sa <= w_sb; p_sb <= w_sa; p_bz <= 1'b1;
                    p_ed <= 20'sd0; p_eb <= 20'sd0;
                end else begin
                    p_xa <= w_xa; p_xb <= w_xb; p_na <= w_na; p_nb <= (w_cb == C_ZERO) ? 64'd0 : w_nb;
                    p_ed <= (w_cb == C_ZERO) ? 20'sd0 : w_xa - w_xb; p_eb <= (w_cb == C_ZERO) ? 20'sd0 : w_xb - w_xa;
                end
                swt <= 3'd3; ss <= (w_op == OP_CMP || w_op == OP_UCMP) ? S_CMPW : S_ADDW;
            end
            OP_MUL: begin
                p_mul <= 1'b1; p_slow <= 1'b1; p_fmt <= w_fmt; p_pc <= w_pc; p_rc <= w_rc;
                p_xa <= w_xa; p_xb <= w_xb; p_na <= w_na; p_nb <= w_nb; p_sa <= w_sa; p_sb <= w_sb;
                swt <= 3'd5; ss <= S_MULW;
            end
            OP_DIV: begin dv_rem <= { 6'd0, w_na }; dv_q <= 68'd0; dv_it <= 7'd0; ss <= S_IT; end
            OP_SQRT: begin
                dv_rad <= w_xa[0] ? { 1'b0, w_na, 1'b0 } : { w_na, 2'b00 };
                dv_rem <= 70'd0; dv_q <= 68'd0; dv_it <= 7'd0; ss <= S_IT;
            end
            OP_PREM, OP_PREM1:
                if (w_scale[8]) begin
                    // half mode: Q = 1 (|a| > |b| / 2): the result b - a of the other sign
                    dv_q <= 68'd0; out_qrnd <= 1'b1;
                    p_v <= 1'b1; p_slow <= 1'b1; p_op <= OP_ADD; p_cvt <= 1'b0; p_int <= 1'b0; p_cmp <= 1'b0; p_ucmp <= 1'b0;
                    p_rnd <= 1'b0; p_rndi <= 1'b0; p_fmt <= w_fmt; p_pc <= w_pc; p_rc <= w_rc;
                    p_sa <= !w_sa; p_sb <= w_sa; p_xa <= w_xb; p_xb <= w_xa; p_na <= w_nb; p_nb <= w_na; p_bz <= 1'b0;
                    p_ed <= w_xb - w_xa; p_eb <= w_xa - w_xb;
                    w_sa <= !w_sa;
                    swt <= 3'd3; ss <= S_ADDW;
                end else begin
                    dv_rem <= { 6'd0, w_na }; dv_q <= 68'd0; dv_it <= 7'd67 - w_scale[6:0]; ss <= S_IT;
                end
            OP_SCALE: begin sr_s <= w_sa; sr_e <= w_xa + $signed({ {2{w_scale[17]}}, w_scale }); sr_m <= { w_na, 3'b000 }; ss <= S_D1; end
            default:  begin sr_s <= w_sa; sr_e <= w_xa; sr_m <= { w_na, 3'b000 }; ss <= S_D1; end   // ROUND, RNDINT(_ND), FIST
            endcase
        end
        // the adder path's result (slow): zero, or round it
        S_ADDW: if (swt != 3'd0) swt <= swt - 3'd1;
        else if (w_op == OP_CVT) begin
            // (CVT through slow mode: the exact result as the fast path's R gives it)
            out_v <= 1'b1; out_tag <= w_tag; out_r <= r_fv; out_wr <= 1'b1; out_exc <= 6'd0; out_c1 <= 1'b0; out_ccw <= 1'b0;
            ss <= S_DONE;
        end else if (a3_zr) begin
            w_k <= K_ZERO; w_ks <= (w_op == OP_PREM || w_op == OP_PREM1) ? w_sa : (w_rc == 2'b01); ss <= S_SPO;
        end else begin
            sr_s <= a3_s; sr_e <= a3_e; sr_m <= a3_m; ss <= S_D1;
        end
        S_CMPW: if (swt != 3'd0) swt <= swt - 3'd1;
                else begin out_cc <= a3_cc; w_k <= K_CMP; ss <= S_SPO; end
        S_MULW: if (swt != 3'd0) swt <= swt - 3'd1;
                else begin sr_s <= m5_s; sr_e <= m5_ee; sr_m <= m5_m; ss <= S_D1; end
        // ---- divide / square root / partial remainder: one quotient bit a cycle
        S_IT: begin
            if (dv_sq) begin
                dv_rem <= dv_ge ? dv_df : dv_mn;
                dv_rad <= { dv_rad[63:0], 2'b00 };
            end else
                dv_rem <= dv_ge ? { dv_df[68:0], 1'b0 } : { dv_rem[68:0], 1'b0 };
            dv_q  <= { dv_q[66:0], dv_ge };
            dv_it <= dv_it + 7'd1;
            if (dv_it == 7'd67) ss <= S_IE;
        end
        S_IE: begin : ie_blk
            reg rnd;
            rnd = (w_op == OP_PREM1) && dv_ge && (dv_rem[64:0] != { 1'b0, w_nb } || dv_q[0]);
            if (w_op == OP_PREM || w_op == OP_PREM1) begin
                out_qrnd <= rnd;
                // the remainder normalized through the adder path: r + 0, or b - r (PREM1 rounded up: other sign)
                p_v <= 1'b1; p_slow <= 1'b1; p_op <= OP_ADD; p_cvt <= 1'b0; p_int <= 1'b0; p_cmp <= 1'b0; p_ucmp <= 1'b0;
                p_rnd <= 1'b0; p_rndi <= 1'b0; p_fmt <= w_fmt; p_pc <= w_pc; p_rc <= w_rc;
                p_xa <= w_scale[7] ? w_xa - $signed({ 13'd0, w_scale[6:0] }) : w_xb;
                p_xb <= w_scale[7] ? w_xa - $signed({ 13'd0, w_scale[6:0] }) : w_xb;
                p_ed <= 20'sd0; p_eb <= 20'sd0;
                if (rnd) begin
                    p_na <= w_nb; p_nb <= dv_rem[64:1]; p_bz <= 1'b0; p_sa <= !w_sa; p_sb <= w_sa; w_sa <= !w_sa;
                end else begin
                    p_na <= dv_rem[64:1]; p_nb <= 64'd0; p_bz <= 1'b1; p_sa <= w_sa; p_sb <= w_sa;
                end
                swt <= 3'd3; ss <= S_ADDW;
            end else if (w_op == OP_DIV) begin
                sr_s <= w_sa ^ w_sb;
                if (dv_q[67]) begin sr_m <= { dv_q[67:2], |dv_q[1:0] | (dv_rem != 70'd0) }; sr_e <= w_xa - w_xb + 20'sd16383; end
                else          begin sr_m <= { dv_q[66:1], dv_q[0] | (dv_rem != 70'd0) };    sr_e <= w_xa - w_xb + 20'sd16382; end
                ss <= S_D1;
            end else begin
                sr_s <= 1'b0;
                sr_m <= { dv_q[67:2], |dv_q[1:0] | (dv_rem != 70'd0) };
                sr_e <= ((w_xa - 20'sd16383) >>> 1) + 20'sd16383;
                ss <= S_D1;
            end
        end
        // ---- round (slow)
        S_D1:  ss <= S_D2;
        S_D2:  begin ss <= S_R; r_slow <= 1'b1; end
        S_R:   begin ss <= S_OUT; r_slow <= 1'b0; end
        S_OUT: begin
            o_r <= ov_r; o_wr <= ov_wr; o_exc <= ov_x; o_c1 <= ov_c1;
            ss <= S_PK;
            if (!w_fist && w_fmt != 2'd1 && w_fmt != 2'd2) begin   // (nothing to pack: the result now)
                out_v <= 1'b1; out_tag <= w_tag; out_wr <= ov_wr; out_exc <= ov_x; out_c1 <= ov_c1; out_r <= ov_r;
                out_ccw <= 1'b0; ss <= S_DONE;
            end
        end
        S_SPO: begin                            // a special result (or a compare)
            o_r <= kval(w_k, w_ks); o_wr <= w_wr; o_exc <= w_exc; o_c1 <= w_c1;
            ss <= S_PK;
            if (!w_fist && ((w_fmt != 2'd1 && w_fmt != 2'd2) || w_k == K_CMP)) begin
                out_v <= 1'b1; out_tag <= w_tag; out_wr <= w_wr; out_exc <= w_exc; out_c1 <= w_c1; out_r <= kval(w_k, w_ks);
                if (w_k != K_CMP) out_ccw <= 1'b0;
                ss <= S_DONE;
            end
        end
        // ---- the result: packed for single / double, FIST's integer step, or as it is
        S_PK: begin
            if (w_fist) begin
                // FIST: the rounded value -> integer (A1: range, shift right by 16446 - e; A2: negation)
                w_pe1 <= o_exc[5]; w_c11 <= o_c1 & o_exc[5];
                p_v <= 1'b1; p_slow <= 1'b1; p_op <= OP_FIST; p_cvt <= 1'b0; p_int <= 1'b1; p_cmp <= 1'b0; p_ucmp <= 1'b0;
                p_rnd <= 1'b0; p_rndi <= 1'b0; p_fmt <= w_fist_fmt; p_bz <= 1'b0;
                // x = 0, y = the value shifted right by 16446 - e; subtracted (negated) when negative (not BCD)
                p_xb <= { 5'd0, o_r[78:64] }; p_nb <= o_r[63:0]; p_xa <= 20'sd16446; p_na <= 64'd0;
                p_ed <= 20'sd16446 - $signed({ 5'd0, o_r[78:64] }); p_eb <= 20'sd16446 - $signed({ 5'd0, o_r[78:64] });
                p_sb <= o_r[79]; p_sa <= o_r[79] && (w_fist_fmt == 2'd3);
                swt <= 3'd2; ss <= S_INTW;
            end else begin
                out_v <= 1'b1; out_tag <= w_tag; out_wr <= o_wr; out_exc <= o_exc; out_c1 <= o_c1;
                out_r <= ((w_fmt == 2'd1 || w_fmt == 2'd2) && o_wr && w_k != K_CMP) ? pk_r : o_r;
                if (w_k != K_CMP) out_ccw <= 1'b0;
                ss <= S_DONE;
            end
        end
        S_INTW: if (swt != 3'd0) swt <= swt - 3'd1;
        else begin
            // (A2 has the integer: a2_m[66:3]; a2_ibd = out of range / invalid, a2_izr = zero)
            out_v <= 1'b1; out_tag <= w_tag; out_ccw <= 1'b0;
            out_wr <= !a2_ibd;
            out_exc <= a2_ibd ? 6'b000001 : { w_pe1, 5'd0 };
            out_c1 <= a2_ibd ? 1'b0 : w_c11;
            out_r <= { o_r[79], 15'd0, a2_izr ? 64'd0 : a2_m[66:3] };
            ss <= S_DONE;
        end
        S_DONE: ss <= S_IDLE;
        default: ss <= S_IDLE;
        endcase
        // ---- fast results (R): an adder-path or multiplier result arriving at R this cycle
        begin
            if ((a3_v && !a3_slow) || (m5_v && !m5_slow)) begin
                out_v <= 1'b1; out_tag <= r_mul ? m5_tag : a3_tag; out_wr <= 1'b1;
                out_r <= r_fv;
                out_exc <= (!r_mul && a3_cmp) ? 6'd0 : r_ovf ? 6'b101000 : { r_inx, 5'd0 };
                out_c1 <= (!r_mul && a3_cmp) ? 1'b0 : r_ovf ? r_oinf : r_inc;
                out_cc <= a3_cc; out_ccw <= !r_mul && a3_cmp;
            end
        end
    end
    if (kl) out_v <= 1'b0;
end
always @(posedge clk) if (ss == S_IDLE && in_v && in_slow && !in_qf) w_fist_fmt <= in_fmt;
assign pipe_busy = p_v || p_mul || a1_v || a2_v || a3_v || m1_v || m2_v || m3_v || m4_v || m5_v;

endmodule
