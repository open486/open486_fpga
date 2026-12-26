// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_dp: FPU3N's datapath (docs/CORE3_FPU.md, unit 2; phase 2: "rare cases as passes through the fast stages").
// A pipeline of passes, one may enter every cycle (an adder-path pass not 2 cycles after a multiply):
//   adder path P0 -> A1 (swap, align, compare) -> A2 (add) -> A3 (normalize, or raw) -> R: out_v 4 cycles after in_v
//   multiplier P0 -> M1-M5 (DSP rows, compression, 1-bit normalization) -> R:          out_v 6 cycles after in_v
// It has no state machine and no special-operand logic: fpu3n_ex classifies, answers special operands itself and
// sequences the rare cases as 1-4 passes (tools/fpu3n/p2model.py is the bit-exact model of every pass and sequence).
// Operands are internal values (IV): sign, exponent (20-bit two's complement, biased by 16383, may be < 1), and a
// significand: a 67 bits (64 + round, guard, sticky: FIN rounds an unrounded value), b 64 bits. fpu3n_ex widens an
// extended operand (exponent field 0 reads as 1). The pass word:
//   in_mul  M path (else A path)                    in_rnd  R rounds (1), or returns the IV unrounded (0: out_s/e/m)
//   in_raw  A3 does not normalize (FIN, INT)        in_fin  FIN: round once with every x87 rule (b = 0 at emin)
//   in_rndi FIN to an integer (RNDINT / FIST)       in_nsw  FIN with UE unmasked: nothing shifted (wrapped instead)
//   in_int  FIST's integer step (b = the value)     in_cmp  CMP / UCMP: out_cc
//   in_cvt  CVT (exact, +0)                         in_zk   an exact zero keeps the sign (FIN, PREM)
//   in_sp   a special result (fpu3n_ex's class table; adder path, b = 0 at a's exponent): 1 the default NaN, 2
//           infinity, 3 zero (sign in_spg), 4 a quieted (a: a NaN, sign in_spg); packed for fmt 1 / 2. Only out_r
//           counts (fpu3n_ex supplies the flags)
//   in_fmt  0 extended by PC, 1 single, 2 double (packed in out_r[31:0] / [63:0]), 3 extended 64-bit; INT: the
//           integer format (0 m16, 1 m32, 2 m64, 3 BCD)
// FIN (b = { s, emin, 0 }, bz): a below emin is shifted right to emin with sticky (the denormalization) unless nsw;
// R rounds at L and handles overflow (masked: infinity / the largest; unmasked: exponent - 24576), underflow
// (unmasked: + 24576), the denormal exponent (0, or emin when the rounding carried into J), tininess after rounding
// (#57: a value that rounds up to the smallest normal raises PE only), and packs single / double.
module fpu3n_dp #(
    parameter TW = 16
) (
    input               clk,
    input               rst_n,
    input               kill,                   // drop everything in flight
    input               in_v,
    input               in_mul,
    input               in_rnd,
    input               in_raw,
    input               in_fin,
    input               in_rndi,
    input               in_nsw,
    input               in_int,
    input               in_cmp,
    input               in_cvt,
    input               in_zk,
    input       [2:0]   in_sp,
    input               in_spg,
    input       [1:0]   in_fmt,
    input       [11:0]  in_cw,                  // the control word's low 12 bits (masks, precision, rounding)
    input               in_sa,
    input signed [19:0] in_ea,
    input       [66:0]  in_ma,
    input               in_az,                  // a is zero (CMP's +-0 = +-0, MUL's zero result)
    input               in_sb,                  // (b's sign, already inverted for SUB)
    input signed [19:0] in_eb,
    input       [63:0]  in_mb,
    input               in_bz,                  // b is zero: its aligned value is 0
    input       [TW-1:0] in_tag,
    output              pipe_busy,              // something is in the pipe
    output reg          out_v,
    output reg  [TW-1:0] out_tag,
    output reg  [79:0]  out_r,
    output reg          out_wr,
    output reg  [5:0]   out_exc,
    output reg          out_c1,
    output reg  [2:0]   out_cc,
    output reg          out_ccw,
    output reg          out_s,                  // rnd = 0: the internal value (out_m = 0: an exact zero)
    output reg signed [19:0] out_e,
    output reg  [66:0]  out_m,
    output              pre_v,                  // a result leaves on out_v exactly two cycles later (pre_tag)
    output      [TW-1:0] pre_tag
);

// (timing) leading zeros of a 67-bit value, flat: per 8-bit group a zero flag and its own count (in parallel), the
// first nonzero group as a one-hot, then an AND-OR of the group counts (about 6 levels)
function [6:0] lzc67f(input [66:0] v);
    reg [71:0] w;
    reg [8:0]  nz, first;
    reg [2:0]  fg [0:8];
    reg [3:0]  g;
    reg [2:0]  f;
    integer i, j;
    begin
        w = { v, 5'b10000 };                    // (a marker: all zero gives group 8, count 3 = 67)
        for (i = 0; i < 9; i = i + 1) begin
            nz[i] = |w[71 - 8*i -: 8];
            fg[i] = 3'd0;
            for (j = 0; j < 8; j = j + 1) if (w[71 - 8*i - 7 + j]) fg[i] = 3'd7 - j[2:0];
        end
        for (i = 0; i < 9; i = i + 1) begin
            first[i] = nz[i];
            for (j = 0; j < i; j = j + 1) first[i] = first[i] && !nz[j];
        end
        g = 4'd0; f = 3'd0;
        for (i = 0; i < 9; i = i + 1) if (first[i]) begin g = g | i[3:0]; f = f | fg[i]; end
        lzc67f = { g, f };
    end
endfunction

wire kl = kill || !rst_n;

// =============================================================================== P0: the pass entering A1 / M1
reg         p_v, p_mul;
reg  [1:0]  p_fmt, p_pc, p_rc;
reg         p_um, p_om;
reg  [TW-1:0] p_tag;
reg         p_sa, p_sb;
reg  signed [19:0] p_xa, p_xb;                  // exponents
reg  [66:0] p_na;
reg  [63:0] p_nb;
reg  signed [19:0] p_ed, p_eb;                  // xa - xb, xb - xa
reg         p_az, p_bz;
reg         p_rnd, p_raw, p_fin, p_rndi, p_nsw, p_int, p_cmp, p_cvt, p_zk, p_spg;
reg  [2:0]  p_sp;
always @(posedge clk) begin
    p_v <= in_v && !in_mul && !kl;
    p_mul <= in_v && in_mul && !kl;
    // (sys100 G2) the pass word without an enable (in_v came from go: ~300 flip-flops): A1 / M1 take it one cycle later,
    // valid by p_v / p_mul
    begin
        p_fmt <= in_fmt; p_pc <= in_cw[9:8]; p_rc <= in_cw[11:10]; p_um <= in_cw[4]; p_om <= in_cw[3]; p_tag <= in_tag;
        p_sa <= in_sa; p_sb <= in_sb;
        p_xa <= in_ea; p_xb <= in_eb;
        p_ed <= in_ea - in_eb; p_eb <= in_eb - in_ea;
        p_na <= in_ma; p_nb <= in_mb; p_az <= in_az; p_bz <= in_bz;
        p_rnd <= in_rnd; p_raw <= in_raw; p_fin <= in_fin; p_rndi <= in_rndi; p_nsw <= in_nsw; p_int <= in_int;
        p_cmp <= in_cmp; p_cvt <= in_cvt; p_zk <= in_zk; p_sp <= in_sp; p_spg <= in_spg;
    end
end

// =============================================================================== A1: swap, align, compare; FIN's flags
wire        a1_swe  = (p_ed[19] && !p_nsw) || p_int;   // xb > xa (FIST: the value is b, shifted to the integer position)
wire        a1_dz   = p_ed == 20'sd0;
wire        a1_sw   = a1_swe && !p_int;          // operands swapped
wire signed [19:0] a1_amt = a1_sw ? p_eb : p_ed;
wire        a1_big  = a1_amt[19:7] != 13'd0 || a1_amt[6:0] >= 7'd67;
wire [66:0] a1_ybx  = a1_sw ? p_na : { p_nb, 3'b000 };
wire [66:0] a1_xm   = a1_sw ? { p_nb, 3'b000 } : p_na;
wire        a1_yz   = a1_swe ? 1'b0 : p_bz;
wire [66:0] a1_ysh  = a1_ybx >> a1_amt[6:0];
wire [66:0] a1_lost = ~({67{1'b1}} << a1_amt[6:0]);
wire        a1_stk  = |(a1_ybx & a1_lost);
wire [66:0] a1_yal  = a1_yz ? 67'd0 : a1_big ? { 66'd0, |a1_ybx } : (a1_ysh | { 66'd0, a1_stk });
// equal exponents: which significand is larger (two 32-bit compares; b's 64 bits against a's top 64)
wire        a1_hgt  = p_nb[63:32] > p_na[66:35], a1_heq = p_nb[63:32] == p_na[66:35];
wire        a1_lgt  = p_nb[31:0]  > p_na[34:3],  a1_leq = p_nb[31:0]  == p_na[34:3];
wire        a1_mgt  = a1_hgt || (a1_heq && a1_lgt);
wire        a1_meq  = a1_heq && a1_leq;
// compare (CMP / UCMP): b larger in magnitude, equal; +-0 = +-0
wire        a1_bgt  = a1_swe || (a1_dz && a1_mgt);
wire        a1_eq   = a1_dz && a1_meq;
wire        a1_gt   = (p_sa != p_sb) ? !p_sa : (p_sa ? a1_bgt : (!a1_bgt && !a1_eq));
wire [2:0]  a1_cc   = ((p_sa == p_sb && a1_eq) || (p_az && p_bz)) ? 3'b100 : a1_gt ? 3'b000 : 3'b001;
// FIST's integer step: the range of the rounded value (p_xb / p_nb: the value; p_sb: its sign)
wire [14:0] a1_e    = p_xb[14:0];
wire        a1_bcdx = p_nb[63:32] > 32'hDE0B_6B3A || (p_nb[63:32] == 32'hDE0B_6B3A && p_nb[31:0] >= 32'h7640_0000);
wire        a1_one  = p_nb == 64'h8000_0000_0000_0000;
wire        a1_ibad = (a1_e == 15'h7FFF) || (a1_e != 15'd0 && !p_nb[63]) || (a1_e > 15'd16446) ||
                      ((p_fmt == 2'd0) && (a1_e > 15'd16398 || (a1_e == 15'd16398 && !(p_sb && a1_one)))) ||
                      ((p_fmt == 2'd1) && (a1_e > 15'd16414 || (a1_e == 15'd16414 && !(p_sb && a1_one)))) ||
                      ((p_fmt == 2'd2) && (a1_e == 15'd16446 && !(p_sb && a1_one))) ||
                      ((p_fmt == 2'd3) && (a1_e > 15'd16442 || (a1_e == 15'd16442 && a1_bcdx)));
// FIN: the format's largest exponent; the flags from a's exponent (v = p_xa, its J = p_na[66]; emin is b's exponent,
// so p_ed = xa - emin)
reg  signed [19:0] a1_emax;
always @*
    if (p_rndi)              a1_emax = 20'sd32766;
    else case (p_fmt)
        2'd1:    a1_emax = 20'sd16510;
        2'd2:    a1_emax = 20'sd17406;
        default: a1_emax = 20'sd32766;
    endcase
wire        a1_tiny = p_ed[19] || (a1_dz && !p_na[66]);
wire        a1_e57  = p_ed == -20'sd1;
wire signed [19:0] a1_dx = p_xa - a1_emax;
reg         a1_v, a1_s, a1_ys, a1_sub, a1_dzs, a1_ibd, a1_izr;
reg  [1:0]  a1_fmt, a1_pc, a1_rc;
reg  [TW-1:0] a1_tag;
reg  signed [19:0] a1_xe;
reg  [66:0] a1_x, a1_y;
reg  [2:0]  a1_ccr;
reg  [2:0]  a1_sp, a2_sp, a3_sp;            // (a special result, in_sp)
reg         a1_spg, a2_spg, a3_spg;
reg         a1_cvt, a1_int, a1_cmp, a1_rnd, a1_raw, a1_fin, a1_rndi, a1_zk, a1_um, a1_om;
reg         a1_tny, a1_57, a1_hg0, a1_eqx, a1_ow0, a1_oweq, a1_uw;
reg  [14:0] a1_emx;
always @(posedge clk) begin
    a1_v <= p_v && !kl;
    a1_fmt <= p_fmt; a1_pc <= p_pc; a1_rc <= p_rc; a1_tag <= p_tag;
    a1_sp <= p_sp; a1_spg <= p_spg;
    a1_cvt <= p_cvt; a1_int <= p_int; a1_cmp <= p_cmp; a1_rnd <= p_rnd; a1_raw <= p_raw; a1_fin <= p_fin;
    a1_rndi <= p_rndi; a1_zk <= p_zk; a1_um <= p_um; a1_om <= p_om;
    a1_s   <= a1_sw ? p_sb : p_sa;
    a1_ys  <= a1_sw ? p_sa : p_sb;
    a1_sub <= p_sa != p_sb;
    a1_xe  <= a1_sw ? p_xb : p_xa;
    a1_x   <= a1_xm;
    a1_y   <= a1_yal;
    // equal exponents, b's significand larger: A2 swaps (not when b is a forced zero; not CVT / INT)
    a1_dzs <= a1_dz && a1_mgt && !p_bz && !p_cvt && !p_int;
    a1_ccr <= a1_cc;
    a1_ibd <= a1_ibad;
    a1_izr <= a1_e == 15'd0;
    a1_tny <= a1_tiny;
    a1_57  <= a1_e57;
    a1_hg0 <= !a1_dx[19] && a1_dx != 20'sd0;             // xa > emax
    a1_eqx <= a1_dx == 20'sd0;
    a1_ow0 <= a1_dx > 20'sd24576;                         // xa - 24576 > emax
    a1_oweq <= a1_dx == 20'sd24576;
    a1_uw  <= p_xa < -20'sd24575;                         // xa + 24576 < 1
    a1_emx <= a1_emax[14:0];
end

// =============================================================================== A2: add / subtract
wire [66:0] a2_xi = a1_dzs ? a1_y : a1_x;
wire [66:0] a2_yi = a1_dzs ? a1_x : a1_y;
wire [67:0] a2_xo = { 1'b0, a2_xi };
wire [67:0] a2_yo = { 1'b0, a2_yi } ^ {68{a1_sub}};
wire [34:0] a2_lo = { 1'b0, a2_xo[33:0] } + { 1'b0, a2_yo[33:0] } + { 34'd0, a1_sub };
(* keep = "true" *) wire [33:0] a2_h0 = a2_xo[67:34] + a2_yo[67:34];
(* keep = "true" *) wire [33:0] a2_h1 = a2_xo[67:34] + a2_yo[67:34] + 34'd1;
wire [67:0] a2_sum = { a2_lo[34] ? a2_h1 : a2_h0, a2_lo[33:0] };
// RNDI: the kept lsb from the exponent: L = 66 - (xe - 16383), at least 3
wire [19:0] a2_li = 20'd16449 - a1_xe;
wire        a2_l3 = a1_xe >= 20'sd16446;
reg         a2_v, a2_s, a2_ibd, a2_izr, a2_sub;
reg  [1:0]  a2_fmt, a2_rc;
reg  [TW-1:0] a2_tag;
reg  [67:0] a2_m;
reg  signed [19:0] a2_e, a2_e1, a2_e2;
reg  [6:0]  a2_L;
reg  [2:0]  a2_cc;
reg         a2_cvt, a2_int, a2_cmp, a2_rnd, a2_raw, a2_fin, a2_rndi, a2_zk, a2_um, a2_om;
reg         a2_tny, a2_57, a2_hg0, a2_eqx, a2_ow0, a2_oweq, a2_uw;
reg  [14:0] a2_emx;
reg  [7:0]  a2_q0, a2_q1;                       // packed exponents for xe / xe + 1: single (xe - 16256 mod 256)
reg  [12:0] a2_eh0, a2_eh1;
reg  [10:0] a2_d0, a2_d1;                       //   and double (xe - 15360 mod 2048)
always @(posedge clk) begin
    a2_v <= a1_v && !kl;
    a2_fmt <= a1_fmt; a2_rc <= a1_rc; a2_tag <= a1_tag;
    a2_sp <= a1_sp; a2_spg <= a1_spg;
    a2_cvt <= a1_cvt; a2_int <= a1_int; a2_cmp <= a1_cmp; a2_cc <= a1_ccr; a2_ibd <= a1_ibd; a2_izr <= a1_izr;
    a2_rnd <= a1_rnd; a2_raw <= a1_raw; a2_fin <= a1_fin; a2_rndi <= a1_rndi; a2_zk <= a1_zk; a2_um <= a1_um;
    a2_om <= a1_om; a2_sub <= a1_sub;
    a2_tny <= a1_tny; a2_57 <= a1_57; a2_hg0 <= a1_hg0; a2_eqx <= a1_eqx; a2_ow0 <= a1_ow0; a2_oweq <= a1_oweq;
    a2_uw <= a1_uw; a2_emx <= a1_emx;
    a2_s  <= a1_dzs ? a1_ys : a1_s;
    a2_m  <= a2_sum;
    a2_e  <= a1_xe;
    a2_e1 <= a1_xe + 20'sd1;
    a2_e2 <= a1_xe + 20'sd2;
    a2_eh0 <= a1_xe[19:7] - 13'd1;              // (timing) A3's e - z / e1 - z: high halves with a borrow
    a2_eh1 <= a1_xe[19:7] + { 12'd0, a1_xe[6:0] == 7'h7F } - 13'd1;
    // the kept lsb: RNDI from the exponent, else the format / precision control
    a2_L  <= a1_rndi ? (a2_l3 ? 7'd3 : a2_li[6:0]) :
             (a1_fmt == 2'd1) ? 7'd43 : (a1_fmt == 2'd2) ? 7'd14 : (a1_fmt == 2'd3) ? 7'd3 :
             (a1_pc == 2'b00) ? 7'd43 : (a1_pc == 2'b11) ? 7'd3 : 7'd14;
    a2_q0 <= a1_xe[7:0] + 8'd128;  a2_q1 <= a1_xe[7:0] + 8'd129;
    a2_d0 <= a1_xe[10:0] + 11'd1024; a2_d1 <= a1_xe[10:0] + 11'd1025;
end

// =============================================================================== A3: normalize (or raw)
wire        a3_hi   = a2_m[67] && !a2_cvt && !a2_raw;
wire [66:0] a3_in   = a2_m[66:0];
(* keep = "true" *) wire [6:0]  a3_z    = lzc67f(a3_in);
wire [7:0]  a3_l0   = { 1'b0, a2_e[6:0] } - { 1'b0, a3_z };     // bit 7: borrow
wire [7:0]  a3_l1   = { 1'b0, a2_e1[6:0] } - { 1'b0, a3_z };
wire [66:0] a3_sh   = a3_in << a3_z;
wire        a3_zero = a2_cvt ? (a3_in == 67'd0) : (a2_m == 68'd0);
reg         a3_v, a3_s, a3_zr, a3_ibd, a3_izr, a3_cmp, a3_int, a3_sub;
reg  [1:0]  a3_fmt, a3_rc;
reg  [TW-1:0] a3_tag;
reg  [66:0] a3_m, a3_lmask, a3_lone;
reg  signed [19:0] a3_e, a3_e1, a3_eo0, a3_eo1, a3_eu0, a3_eu1;
reg  [2:0]  a3_cc;
reg  [7:0]  a3_q0, a3_q1;
reg  [10:0] a3_d0, a3_d1;
reg         a3_cvt, a3_rnd, a3_fin, a3_rndi, a3_zk, a3_um, a3_om;
reg         a3_tny, a3_57, a3_hg0, a3_eqx, a3_ow0, a3_oweq, a3_uw;
reg  [14:0] a3_emx;
reg  [63:0] a3_raw;                             // FIST: the integer (A2's sum, unnormalized)
always @(posedge clk) begin
    a3_v <= a2_v && !kl;
    a3_fmt <= a2_fmt; a3_rc <= a2_rc; a3_tag <= a2_tag; a3_cmp <= a2_cmp;
    a3_int <= a2_int; a3_cc <= a2_cc; a3_ibd <= a2_ibd; a3_izr <= a2_izr; a3_sub <= a2_sub;
    a3_q0 <= a2_q0; a3_q1 <= a2_q1; a3_d0 <= a2_d0; a3_d1 <= a2_d1; a3_cvt <= a2_cvt;
    a3_sp <= a2_sp; a3_spg <= a2_spg;
    a3_rnd <= a2_rnd; a3_fin <= a2_fin; a3_rndi <= a2_rndi; a3_zk <= a2_zk; a3_um <= a2_um; a3_om <= a2_om;
    a3_tny <= a2_tny; a3_57 <= a2_57; a3_hg0 <= a2_hg0; a3_eqx <= a2_eqx; a3_ow0 <= a2_ow0; a3_oweq <= a2_oweq;
    a3_uw <= a2_uw; a3_emx <= a2_emx;
    a3_s   <= a2_s;
    a3_zr  <= a3_zero;
    a3_raw <= a2_m[66:3];
    // the wrapped exponents (fields: mod 2^15, -24576 = +2000h, +24576 = -2000h: the top two bits)
    a3_eo0 <= { 5'd0, a2_e[14:13] + 2'd1, a2_e[12:0] };  a3_eo1 <= { 5'd0, a2_e1[14:13] + 2'd1, a2_e1[12:0] };
    a3_eu0 <= { 5'd0, a2_e[14:13] - 2'd1, a2_e[12:0] };  a3_eu1 <= { 5'd0, a2_e1[14:13] - 2'd1, a2_e1[12:0] };
    if (a2_raw) begin
        a3_m <= a2_m[66:0]; a3_e <= a2_e; a3_e1 <= a2_e1;
    end else if (a3_hi) begin
        a3_m <= a2_m[67:1] | { 66'd0, a2_m[0] }; a3_e <= a2_e1; a3_e1 <= a2_e2;
    end else begin
        a3_m <= a3_sh; a3_e <= { a3_l0[7] ? a2_eh0 : a2_e[19:7], a3_l0[6:0] }; a3_e1 <= { a3_l1[7] ? a2_eh1 : a2_e1[19:7], a3_l1[6:0] };
    end
    a3_lmask  <= {67{1'b1}} << a2_L;
    a3_lone   <= 67'd1 << a2_L;
end

// =============================================================================== M1-M5: the multiplier
// A = a3:a2:a1:a0 (13 / 17 / 17 / 17 bits), B = b2:b1:b0 (16 / 24 / 24 bits). Row i = a_i * B by a chain of three
// DSPs: P_i0 = a_i b0, P_i1 = a_i b1 + (P_i0 >> 24), P_i2 = a_i b2 + (P_i1 >> 24); the low 24 bits of P_i0 / P_i1 are
// final. Rows at 2^0, 2^17, 2^34, 2^51 are added in M4 (4:2 compression, low 64 bits) and M5 (high 64 bits).
reg         m1_v, m2_v, m3_v, m4_v, m5_v, m1_s, m2_s, m3_s, m4_s, m5_s;
reg         m1_zr, m2_zr, m3_zr, m4_zr, m5_zr, m1_rnd, m2_rnd, m3_rnd, m4_rnd, m5_rnd;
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
wire [63:0] p_ma = p_na[66:3];
wire [16:0] p_ai [0:3];
assign p_ai[0] = p_ma[16:0]; assign p_ai[1] = p_ma[33:17]; assign p_ai[2] = p_ma[50:34]; assign p_ai[3] = { 4'd0, p_ma[63:51] };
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
    m1_zr <= p_az || p_bz; m2_zr <= m1_zr; m3_zr <= m2_zr; m4_zr <= m3_zr; m5_zr <= m4_zr;
    m1_rnd <= p_rnd; m2_rnd <= m1_rnd; m3_rnd <= m2_rnd; m4_rnd <= m3_rnd; m5_rnd <= m4_rnd;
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

// =============================================================================== R: rounding
wire        r_mul  = m5_v;
wire [66:0] r_m    = r_mul ? m5_m : a3_m;
wire [66:0] r_lmk  = r_mul ? m5_lmask : a3_lmask;
wire [66:0] r_lon  = r_mul ? m5_lone : a3_lone;
wire        r_s    = r_mul ? m5_s : a3_s;
wire [1:0]  r_rc   = r_mul ? m5_rc : a3_rc;
wire signed [19:0] r_e  = r_mul ? m5_ee : a3_e;
wire signed [19:0] r_e1 = r_mul ? m5_ee1 : a3_e1;
wire [1:0]  r_fmt  = r_mul ? m5_fmt : a3_fmt;
wire        r_fin  = !r_mul && a3_fin;
wire        r_rbit = r_mul ? m5_rnd : a3_rnd;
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
// #57 (tininess after rounding): FIN of a value one below emin (A1 shifted it right by one: m) is not tiny when the
// normalized value, rounded at its own precision (one bit lower: L - 1), carries out - it becomes 2^emin. That is:
// m[65:L - 1] all ones (r_pa[66]: the bits from L up; r_rb: bit L - 1) and the rounding at L - 1 increments (to
// nearest: bit L - 2, the kept lsb being 1; up / down: anything below L - 1, r_sb)
wire        r_rb2  = |(a3_m & (a3_lone >> 2));
wire        r_t57  = a3_57 && r_pa[66] && r_rb && ((a3_rc == 2'b00) ? r_rb2 : (a3_rc == 2'b01) ? (r_sb && a3_s) :
                                                   (a3_rc == 2'b10) ? (r_sb && !a3_s) : 1'b0);
// one-pass results (fmt 0 / 3): overflow -> infinity / the largest finite
wire        r_ovf  = (r_fmt == 2'd0 || r_fmt == 2'd3) && (r_e > 20'sd32766 || (r_cy && r_e == 20'sd32766));
wire        r_oinf = (r_rc == 2'b00) || (r_rc == 2'b01 && r_s) || (r_rc == 2'b10 && !r_s);
wire [63:0] r_ones = (r_fmt == 2'd3 || (r_fmt == 2'd0 && r_lon[3])) ? 64'hFFFF_FFFF_FFFF_FFFF :
                     r_lon[43] ? { 24'hFFFFFF, 40'd0 } : { 53'h1F_FFFF_FFFF_FFFF, 11'd0 };
wire [14:0] r_xe   = r_cy ? r_e1[14:0] : r_e[14:0];
wire [7:0]  r_x32  = r_cy ? a3_q1 : a3_q0;
wire [10:0] r_x64  = r_cy ? a3_d1 : a3_d0;
wire        r_zr   = r_mul ? m5_zr : a3_zr;
wire        r_zs   = r_mul ? m5_s : a3_cvt ? 1'b0 : (a3_sub && !a3_zk) ? (a3_rc == 2'b01) : a3_s;
wire        r_f12  = r_fmt == 2'd1 || r_fmt == 2'd2;
// FIN's cases (A1's flags from the unrounded exponent)
wire        f_shift = a3_um || a3_rndi;
wire        f_ovf  = !a3_tny && (a3_hg0 || (r_cy && a3_eqx));
wire        f_owr  = !r_f12 && (a3_ow0 || (r_cy && a3_oweq));
wire        f_uwz  = r_fin && a3_tny && !f_shift && !r_f12 && a3_uw;
// (#57 with UE unmasked: nothing was denormalized, the value one below emin rounded at L carries out to 2^emin - not
//  tiny: the ordinary result, PE / C1, no UE)
wire        f_uwr  = a3_tny && !f_shift && !(a3_57 && r_cy);
wire        f_den  = r_fin && a3_tny && f_shift;
reg  [79:0] r_fv;
reg  [5:0]  r_fx;
reg         r_fc1, r_fwr;
always @* begin : r_blk
    reg [14:0] e;
    reg        inf, mx, ez;
    inf = 1'b0; mx = 1'b0; ez = 1'b0;
    r_fx = { r_inx, 5'd0 }; r_fc1 = r_inc; r_fwr = 1'b1;
    e = r_xe;
    if (r_fin) begin
        if (f_ovf) begin
            r_fx[3] = 1'b1;
            if (f_owr && !a3_om) begin r_fx[5] = 1'b1; r_fc1 = 1'b1; inf = 1'b1; end
            else if (a3_om) begin r_fx[5] = 1'b1; r_fc1 = r_oinf; inf = r_oinf; mx = !r_oinf; end
            else begin
                e = r_cy ? a3_eo1[14:0] : a3_eo0[14:0];
                if (r_f12) begin r_fwr = 1'b0; r_fx[5] = 1'b0; r_fc1 = 1'b0; end
            end
        end else if (f_uwz) begin
            r_fx[4] = 1'b1; r_fx[5] = 1'b1; r_fc1 = 1'b0;
        end else if (f_uwr) begin
            r_fx[4] = 1'b1;
            e = r_cy ? a3_eu1[14:0] : a3_eu0[14:0];
            if (r_f12) begin r_fwr = 1'b0; r_fx[5] = 1'b0; r_fc1 = 1'b0; end
        end else if (f_den) begin
            ez = !r_rnd[66];                    // (J after the rounding: emin, else a denormal / zero)
            e = r_rnd[66] ? r_e[14:0] : 15'd0;
            r_fx[4] = r_inx && !a3_rndi && !r_t57;
        end
    end else if (r_ovf) begin
        r_fx = 6'b101000; r_fc1 = r_oinf; inf = r_oinf; mx = !r_oinf;
    end
    if (r_zr) begin
        r_fx = 6'd0; r_fc1 = 1'b0; r_fwr = 1'b1;
        r_fv = (r_fmt == 2'd1) ? { 48'd0, r_zs, 31'd0 } : (r_fmt == 2'd2) ? { 16'd0, r_zs, 63'd0 } : { r_zs, 79'd0 };
    end else if (f_uwz && !f_ovf)
        r_fv = { r_s, 79'd0 };                  // (fmt 0 / 3 only)
    else if (r_fmt == 2'd1)
        r_fv = { 48'd0, r_s, inf ? 8'hFF : mx ? 8'hFE : ez ? 8'h00 : f_den ? a3_q0 : r_x32,
                 (inf || mx) ? { 23{mx} } : r_rnd[65:43] };
    else if (r_fmt == 2'd2)
        r_fv = { 16'd0, r_s, inf ? 11'h7FF : mx ? 11'h7FE : ez ? 11'h000 : f_den ? a3_d0 : r_x64,
                 (inf || mx) ? { 52{mx} } : r_rnd[65:14] };
    else if (inf)
        r_fv = { r_s, 15'h7FFF, 64'h8000_0000_0000_0000 };
    else if (mx)
        r_fv = { r_s, r_fin ? a3_emx : 15'h7FFE, r_ones };
    else
        r_fv = { r_s, e, r_rnd[66:3] };
end

// a special result (fpu3n_ex's class table): the default NaN, an infinity, a zero, a quieted NaN (a3_raw: a's
// significand, nothing shifted), packed for single / double
wire        sp_e   = a3_sp != 3'd3;             // exponent all ones (else zero)
wire        sp_s   = (a3_sp == 3'd1) || a3_spg;
wire [62:0] sp_f   = (a3_sp == 3'd1) ? { 1'b1, 62'd0 } : (a3_sp == 3'd4) ? { 1'b1, a3_raw[61:0] } : 63'd0;
wire [79:0] sp_r   = (a3_fmt == 2'd1) ? { 48'd0, sp_s, {8{sp_e}}, sp_f[62:40] } :
                     (a3_fmt == 2'd2) ? { 16'd0, sp_s, {11{sp_e}}, sp_f[62:11] } :
                     { sp_s, {15{sp_e}}, sp_e, sp_f };
always @(posedge clk) begin
    out_v <= !kl && (a3_v || m5_v);
    out_tag <= r_mul ? m5_tag : a3_tag;
    out_e <= r_e; out_m <= r_m;                 // (an exact zero: r_m is 0)
    out_s <= r_zr ? r_zs : r_s;
    out_cc <= a3_cc; out_ccw <= !r_mul && a3_cmp;
    if (!r_mul && a3_int) begin
        out_r <= { 16'd0, a3_izr ? 64'd0 : a3_raw }; out_wr <= !a3_ibd; out_exc <= { 5'd0, a3_ibd }; out_c1 <= 1'b0;
    end else if ((!r_mul && a3_cmp) || !r_rbit) begin
        out_r <= r_fv; out_wr <= 1'b1; out_exc <= 6'd0; out_c1 <= 1'b0;
    end else begin
        out_r <= r_fv; out_wr <= r_fwr; out_exc <= r_fx; out_c1 <= r_fc1;
    end
    if (!r_mul && a3_sp != 3'd0) out_r <= sp_r;
end
// (the control's early wake-up) A2 / M4 of a pass: out_v two cycles later, never both (one R)
assign pre_v   = !kl && (a2_v || m4_v);
assign pre_tag = m4_v ? m4_tag : a2_tag;
assign pipe_busy = p_v || p_mul || a1_v || a2_v || a3_v || m1_v || m2_v || m3_v || m4_v || m5_v;

endmodule
