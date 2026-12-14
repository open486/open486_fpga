// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_ex: FPU3N's execution unit as the control half sees it (docs/CORE3_FPU.md, "FPU3N unit interfaces";
// phase 2: "rare cases as passes through the fast stages"): fpu3n_dp (a pipeline of passes), fpu3n_div, the load
// conversion LDF, and a small sequencer for the rare cases, behind one request port with registered ready outputs.
//   Issue: a request is taken when rdy is 1 (all three rdy_* are the same signal: a one-entry holding register is
//   empty). A request that cannot enter this cycle waits in the holding register (rdy falls).
//   One pass (fast): the request's operand classes are in its op's group (ADD / SUB: zero or MID, HI too with OE
//   masked, fmt 0 / 3; MUL: zero or MID x zero or MID, fmt 0 / 3; ROUND / RNDINT: any finite nonzero or zero
//   operand, RNDINT a denormal too with DE masked; CMP / UCMP: finite or infinite, denormals (not pseudo-denormals)
//   with DE masked; CVT) and no denormal raises an unmasked DE. It enters fpu3n_dp at once (adder path 4 cycles, MUL
//   6), one a cycle (an adder-path op not 2 cycles after a MUL). Its exponents go in as they are (no widening of
//   exponent 0: in every one-pass case a zero or a true denormal gives the same result - the alignment shifts it out,
//   or the compare / zero test does not depend on it). SCALE is always sequenced (the scale is added to va's
//   exponent, then FIN): the P0 adder no longer adds it.
//   Else (the sequencer, only with everything empty, one at a time): the class table (special operands, invalid
//   operations, zero divide, unmasked DE: no pass) or the rare passes - NORM of a denormal operand, OPADD / OPSUB /
//   OPMUL (unrounded) then FIN, the divider then FIN (DIV / SQRT), RNDI then INT (FIST), the divider then the
//   remainder pass PJ (PREM / PREM1, then FIN when an operand is small), CMPABS (two NaNs). Every value is rounded
//   exactly once (tools/fpu3n/p2model.py: the bit-exact model of these sequences).
//   LDF (op 15): m32 (fmt 1) / m64 (fmt 2) in a[63:0] -> extended. Normal / zero / infinity / NaN: a 4-cycle path of
//   its own (an SNaN: IE, quieted when masked, no write when not); a denormal: the datapath's CVT (exact) plus DE
//   (no write when DE is unmasked).
module fpu3n_ex #(
    parameter TW = 8
) (
    input               clk,
    input               rst_n,
    input               kill,
    input               in_v,
    input       [4:0]   in_op,
    input       [79:0]  in_a,
    input       [79:0]  in_b,
    input       [11:0]  in_cw,
    input       [1:0]   in_fmt,
    input       [1:0]   in_den,
    input signed [17:0] in_scale,
    input       [TW-1:0] in_tag,
    output              rdy_add,
    output              rdy_mul,
    output              rdy_it,
    output              idle,
    output reg          out_v,
    output reg [TW-1:0] out_tag,
    output reg  [79:0]  out_r,
    output reg          out_wr,
    output reg  [5:0]   out_exc,
    output reg          out_c1,
    output reg  [2:0]   out_cc,
    output reg          out_ccw,
    output reg  [63:0]  out_q,
    output reg          out_qrnd,
    output              pre_v,      // a result leaves on out_v exactly two cycles later, with tag pre_tag (one-pass
    output    [TW-1:0]  pre_tag     //   operations and LDF; sequenced results come without it)
);

localparam [4:0] OP_ADD = 5'd0, OP_SUB = 5'd1, OP_MUL = 5'd2, OP_DIV = 5'd3, OP_SQRT = 5'd4, OP_ROUND = 5'd5,
                 OP_RNDINT = 5'd6, OP_RNDINT_ND = 5'd7, OP_SCALE = 5'd8, OP_PREM = 5'd9, OP_PREM1 = 5'd10,
                 OP_CMP = 5'd11, OP_UCMP = 5'd12, OP_CVT = 5'd13, OP_FIST = 5'd14, OP_LDF = 5'd15;
// operand classes (docs/CORE3_FPU.md, phase 2: MID x MID / MID + MID can be neither tiny nor huge)
localparam [3:0] K_ZERO = 4'd0, K_MID = 4'd1, K_LO = 4'd2, K_HI = 4'd3, K_DEN = 4'd4, K_INF = 4'd5, K_QNAN = 4'd6,
                 K_SNAN = 4'd7, K_BAD = 4'd8;
function [3:0] cls(input [79:0] v);
    begin
        if (v[78:64] == 15'h7FFF) begin
            if (!v[63])                  cls = K_BAD;
            else if (v[62:0] == 63'd0)   cls = K_INF;
            else if (v[62])              cls = K_QNAN;
            else                         cls = K_SNAN;
        end else if (v[78:64] == 15'd0)  cls = (v[63:0] == 64'd0) ? K_ZERO : K_DEN;
        else if (!v[63])                 cls = K_BAD;
        else if (v[78:64] < 15'h2000)    cls = K_LO;
        else if (v[78:64] <= 15'h5FFD)   cls = K_MID;
        else                             cls = K_HI;
    end
endfunction
// special results (fpu3n_dp's in_sp): the default NaN, an infinity, a zero, a quieted NaN (the pass's a)
localparam [2:0] SP_NAN = 3'd1, SP_INF = 3'd2, SP_ZERO = 3'd3, SP_QA = 3'd4;
function signed [19:0] emin_of(input [1:0] f, input rndi);
    emin_of = rndi ? 20'sd16383 : (f == 2'd1) ? 20'sd16257 : (f == 2'd2) ? 20'sd15361 : 20'sd1;
endfunction

wire kl = kill || !rst_n;

// ---- holding register
reg          h_v;
reg  [4:0]   h_op;
reg  [79:0]  h_a, h_b;
reg  [11:0]  h_cw;
reg  [1:0]   h_fmt, h_den;
reg  signed [17:0] h_scale;
reg  [TW-1:0] h_tag;
// (sys100 F1) copies of h_v for the operand selects (h_v's fan-out was ~630: 1.1 ns of route on its first hop);
// each loaded exactly as h_v, kept apart (dont_touch)
(* dont_touch = "true" *) reg [4:0] h_vc;
wire         s_v     = h_v || in_v;
wire [4:0]   s_op    = h_vc[4] ? h_op : in_op;
wire [79:0]  s_a     = { h_vc[1] ? h_a[79:40] : in_a[79:40], h_vc[0] ? h_a[39:0] : in_a[39:0] };
wire [79:0]  s_b     = { h_vc[3] ? h_b[79:40] : in_b[79:40], h_vc[2] ? h_b[39:0] : in_b[39:0] };
wire [11:0]  s_cw    = h_vc[4] ? h_cw : in_cw;
wire [1:0]   s_fmt   = h_vc[4] ? h_fmt : in_fmt;
wire [1:0]   s_den   = h_vc[4] ? h_den : in_den;
wire signed [17:0] s_scale = h_vc[4] ? h_scale : in_scale;
wire [TW-1:0] s_tag  = h_vc[4] ? h_tag : in_tag;

// ---- LDF: classify / rebias (a normal, zero, infinity, NaN) or the datapath's CVT (a denormal)
wire         l_sgl   = s_fmt == 2'd1;
wire         l_s     = l_sgl ? s_a[31] : s_a[63];
wire         l_emax  = l_sgl ? (s_a[30:23] == 8'hFF) : (s_a[62:52] == 11'h7FF);
wire         l_ez    = l_sgl ? (s_a[30:23] == 8'd0) : (s_a[62:52] == 11'd0);
wire         l_fz    = l_sgl ? (s_a[22:0] == 23'd0) : (s_a[51:0] == 52'd0);
wire [63:0]  l_frac  = l_sgl ? { s_a[22:0], 41'd0 } : { s_a[51:0], 12'd0 };     // fraction at the top
wire         l_snan  = l_emax && !l_frac[63] && !l_fz;
wire         l_den   = l_ez && !l_fz;
wire [14:0]  l_e     = l_sgl ? ({ 7'd0, s_a[30:23] } + 15'd16256) : ({ 4'd0, s_a[62:52] } + 15'd15360);
// a denormal through CVT (fmt[0] = 1): value = a[63:0] * 2^(a[78:64] - 16446)
wire [79:0]  l_cvt   = l_sgl ? { s_a[31], 15'd16297, 41'd0, s_a[22:0] } : { s_a[63], 15'd15372, 12'd0, s_a[51:0] };
wire         l_dp    = s_op == OP_LDF && l_den;                 // LDF by the datapath
wire         l_own   = s_op == OP_LDF && !l_den;                // LDF by its own path

// ---- the request's classes and the one-pass decision
wire [3:0]   ka = cls(s_a), kb = cls(s_b);
wire         ka_fin = ka == K_ZERO || ka == K_MID || ka == K_LO || ka == K_HI;
wire         kb_fin = kb == K_ZERO || kb == K_MID || kb == K_LO || kb == K_HI;
wire         ka_zm  = ka == K_ZERO || ka == K_MID, kb_zm = kb == K_ZERO || kb == K_MID;
wire         s_dm = s_cw[1], s_om = s_cw[3];
wire         s_f03 = s_fmt == 2'd0 || s_fmt == 2'd3;
wire         s_dna = (ka == K_DEN || s_den[0]) && s_op != OP_ROUND && s_op != OP_RNDINT_ND && s_op != OP_FIST &&
                     s_op != OP_CVT && s_op != OP_LDF;
wire         s_dnb = (kb == K_DEN || s_den[1]) && (s_op == OP_ADD || s_op == OP_SUB || s_op == OP_MUL ||
                     s_op == OP_DIV || s_op == OP_CMP || s_op == OP_UCMP);
wire         s_one = ((s_op == OP_ADD || s_op == OP_SUB) && s_f03 && (ka_zm || (s_om && ka == K_HI)) &&
                      (kb_zm || (s_om && kb == K_HI))) ||
                     (s_op == OP_MUL && s_f03 && ka_zm && kb_zm) ||
                     (s_op == OP_ROUND && ka_fin) ||
                     (s_op == OP_RNDINT && (ka_fin || (ka == K_DEN && s_dm))) ||
                     (s_op == OP_RNDINT_ND && (ka_fin || ka == K_DEN)) ||
                     ((s_op == OP_CMP || s_op == OP_UCMP) && (ka_fin || ka == K_INF || (ka == K_DEN && s_dm && !s_a[63])) &&
                      (kb_fin || kb == K_INF || (kb == K_DEN && s_dm && !s_b[63]))) ||
                     s_op == OP_CVT || l_dp;
wire         s_fast  = s_one && !((s_dna || s_dnb) && !s_dm);

// ---- the sequencer's state
localparam [4:0] Q_IDLE = 5'd0, Q_TAB = 5'd1, Q_NA = 5'd2, Q_NAW = 5'd3, Q_NB = 5'd4, Q_NBW = 5'd5, Q_OP = 5'd6,
                 Q_OPW = 5'd7, Q_DIV = 5'd8, Q_PJ = 5'd9, Q_PJW = 5'd10, Q_FIN = 5'd11, Q_FINW = 5'd12,
                 Q_RIW = 5'd13, Q_INT = 5'd14, Q_INTW = 5'd15, Q_NANW = 5'd16, Q_CMPW = 5'd17, Q_HM = 5'd18,
                 Q_SP = 5'd19, Q_SPW = 5'd20;
reg  [4:0]   qs;
wire         q_busy = qs != Q_IDLE;
reg  [4:0]   w_op;
reg  [11:0]  w_cw;
reg  [1:0]   w_fmt;
reg  signed [17:0] w_scale;
reg  [TW-1:0] w_tag;
reg  [79:0]  w_a, w_b, w_t;
reg  [8:0]   w_ca, w_cb;                         // (one-hot: bit K_*)
reg          w_sa, w_sb, w_dn, w_var, w_hpe, w_hc1;
reg          va_s, vb_s;                        // the temporaries: internal values
reg  signed [19:0] va_e, vb_e;
reg  [66:0]  va_m, vb_m;
reg          pj_bz;
wire         w_im = w_cw[0], w_dm = w_cw[1], w_zm = w_cw[2], w_um = w_cw[4];
wire [1:0]   w_pc = w_cw[9:8];

// ---- the class table (special operands, invalid operations, zero divide, unmasked DE), from the registered classes
wire         ta_nan = w_ca[K_QNAN] || w_ca[K_SNAN], tb_nan = w_cb[K_QNAN] || w_cb[K_SNAN];
wire         t_snan = w_ca[K_SNAN] || w_cb[K_SNAN];
wire         w_cmp  = w_op == OP_CMP || w_op == OP_UCMP;
wire         w_mds  = w_op == OP_MUL || w_op == OP_DIV;
wire         w_sx   = w_sa ^ w_b[79];           // MUL / DIV: the result's sign
reg          tb_hit, tb_nan2, tb_wr, tb_ccw, tb_sg, tb_nb;
reg  [2:0]   tb_sp;                             // the result: SP_* (made by fpu3n_dp's R stage)
reg  [5:0]   tb_exc;
reg  [2:0]   tb_cc;
always @* begin
    tb_hit = 1'b1; tb_nan2 = 1'b0; tb_wr = 1'b1; tb_ccw = 1'b0; tb_cc = 3'b111; tb_exc = 6'd0;
    tb_sp = SP_ZERO; tb_sg = w_sa; tb_nb = 1'b0;
    if (w_cmp) begin
        tb_wr = 1'b0;
        if (w_ca[K_BAD] || w_cb[K_BAD] || ((w_op == OP_CMP) ? (ta_nan || tb_nan) : t_snan)) begin
            tb_exc = 6'd1; tb_ccw = 1'b1;
        end else if (ta_nan || tb_nan) tb_ccw = 1'b1;
        else if (w_dn && !w_dm) tb_exc = 6'b000010;
        else tb_hit = 1'b0;                     // (a pseudo-denormal: the compare pass)
    end else if (w_op == OP_FIST) begin
        tb_hit = w_ca[K_BAD] || ta_nan || w_ca[K_INF];
        tb_wr = 1'b0; tb_exc = 6'd1;
    end else if (w_op == OP_PREM || w_op == OP_PREM1)
        tb_hit = 1'b0;                          // (FPREM's microcode: finite nonzero operands)
    else if (w_ca[K_BAD] || w_cb[K_BAD]) begin
        tb_exc = 6'd1; tb_wr = w_im; tb_sp = SP_NAN;
    end else if (ta_nan || tb_nan) begin
        tb_exc = { 5'd0, t_snan }; tb_wr = w_im || !t_snan;
        tb_nan2 = ta_nan && tb_nan;
        tb_sp = SP_QA; tb_nb = !ta_nan; tb_sg = ta_nan ? w_sa : w_b[79];
    end else if (((w_op == OP_ADD || w_op == OP_SUB) && w_ca[K_INF] && w_cb[K_INF] && w_sa != w_sb) ||
                 (w_op == OP_MUL && ((w_ca[K_INF] && w_cb[K_ZERO]) || (w_ca[K_ZERO] && w_cb[K_INF]))) ||
                 (w_op == OP_DIV && ((w_ca[K_INF] && w_cb[K_INF]) || (w_ca[K_ZERO] && w_cb[K_ZERO]))) ||
                 (w_op == OP_SQRT && w_sa && !w_ca[K_ZERO])) begin
        tb_exc = 6'd1; tb_wr = w_im; tb_sp = SP_NAN;
    end else if (w_op == OP_DIV && w_cb[K_ZERO] && !w_ca[K_INF]) begin
        tb_exc = 6'b000100; tb_wr = w_zm; tb_sp = SP_INF; tb_sg = w_sx;
    end else if (w_dn && !w_dm) begin
        tb_exc = 6'b000010; tb_wr = 1'b0;
    end else begin
        tb_exc = { 4'd0, w_dn, 1'b0 };
        if ((w_op == OP_ADD || w_op == OP_SUB) && w_ca[K_INF])      begin tb_sp = SP_INF; tb_sg = w_sa; end
        else if ((w_op == OP_ADD || w_op == OP_SUB) && w_cb[K_INF]) begin tb_sp = SP_INF; tb_sg = w_sb; end
        else if (w_mds && (w_ca[K_INF] || (w_op == OP_MUL && w_cb[K_INF]))) begin tb_sp = SP_INF; tb_sg = w_sx; end
        else if (w_op == OP_DIV && (w_cb[K_INF] || w_ca[K_ZERO])) begin tb_sp = SP_ZERO; tb_sg = w_sx; end
        else if ((w_op == OP_SQRT || w_op == OP_ROUND || w_op == OP_SCALE || w_op == OP_RNDINT ||
                  w_op == OP_RNDINT_ND) && (w_ca[K_INF] || (w_op == OP_SQRT && w_ca[K_ZERO])))
            tb_sp = (w_ca[K_INF]) ? SP_INF : SP_ZERO;         // (a itself: an infinity or a zero)
        else tb_hit = 1'b0;
    end
end

// ---- the sequencer's result flags (its last pass's out_r leaves directly, with these or the pass's own flags)
reg          t_wr, t_ccw, t_qrnd, pm_nop, nsel;
wire         pm_pd = pm_nop && w_a[78:64] == 15'd0;    // (PREM's a itself: a pseudo-denormal keeps exponent 0)
reg  [5:0]   t_exc;
reg  [2:0]   t_cc;
reg  [63:0]  t_q;
wire [5:0]   w_de = { 4'd0, w_dn, 1'b0 };
wire         w_nna = w_ca[K_DEN] && (w_op == OP_MUL || w_op == OP_DIV || w_op == OP_SQRT || w_op == OP_ROUND ||
                     w_op == OP_SCALE || w_op == OP_PREM || w_op == OP_PREM1);
wire         w_nnb = w_cb[K_DEN] && (w_op == OP_MUL || w_op == OP_DIV || w_op == OP_PREM || w_op == OP_PREM1);
reg          pm_gt;                             // (PREM half mode: |a| > |b| / 2)
always @(posedge clk) pm_gt <= va_m[66:3] > vb_m[66:3];
wire [6:0]   pr_n  = w_scale[6:0];


// the sequencer issues its pass in the state that builds it (the state then moves on to wait for the result)
wire         q_iss = (qs == Q_TAB && (tb_hit || w_cmp)) || qs == Q_SP || (qs == Q_NA && w_nna) || (qs == Q_NB && w_nnb) ||
                     (qs == Q_OP && (w_op == OP_ADD || w_op == OP_SUB || w_op == OP_MUL || w_op == OP_FIST)) ||
                     qs == Q_PJ || qs == Q_FIN || qs == Q_INT;


reg  [4:0]   lp_v;                              // LDF's own path (below)
// ---- datapath
wire         d_v, d_wr, d_c1, d_ccw, d_s, d_pre_v;
wire [TW+4:0] d_tag, d_pre_tag;                 // { sequencer, cmp, LDF denormal, DM, DE, tag }
wire [79:0]  d_r;
wire [5:0]   d_exc;
wire [2:0]   d_cc;
wire signed [19:0] d_e;
wire [66:0]  d_m;
wire         d_pbusy;
reg  [1:0]   mul_h;                             // a MUL issued 1 / 2 cycles ago
wire         s_add   = s_op != OP_MUL;
wire         go      = s_v && !q_busy && !(s_add && mul_h[1]) && ((l_own || s_fast) || (!d_pbusy && lp_v == 5'd0)) &&
                       s_op[4:0] <= 5'd15;
wire         f_go    = go && s_fast;            // one pass
wire         q_go    = go && !s_fast && !l_own; // the sequencer takes it

// one pass: the pass word from the request
wire         f_fin   = s_op == OP_ROUND || s_op == OP_RNDINT || s_op == OP_RNDINT_ND;
wire         f_rndi  = s_op == OP_RNDINT || s_op == OP_RNDINT_ND;
wire         f_cvt   = s_op == OP_CVT || l_dp;
wire [79:0]  f_a     = l_dp ? l_cvt : s_a;
wire         f_fmt0  = l_dp ? 1'b1 : s_fmt[0];
wire signed [19:0] f_ea = $signed({ 5'd0, f_a[78:64] });
wire signed [19:0] f_eb = $signed({ 5'd0, s_b[78:64] });
wire [1:0]   f_fmt   = f_cvt ? 2'd3 : f_rndi ? 2'd0 : s_fmt;

// sequencer passes (from its registers, by state)
reg  [2:0]   qp_sp;
reg          qp_spg;
reg          qp_v, qp_mul, qp_rnd, qp_raw, qp_fin, qp_rndi, qp_nsw, qp_int, qp_cmp, qp_zk, qp_sa, qp_az, qp_sb, qp_bz;
reg  [1:0]   qp_fmt;
reg  [11:0]  qp_cw;
reg  signed [19:0] qp_ea, qp_eb;
reg  [66:0]  qp_ma;
reg  [63:0]  qp_mb;
always @* begin
    qp_v = 1'b0; qp_mul = 1'b0; qp_rnd = 1'b0; qp_raw = 1'b0; qp_fin = 1'b0; qp_rndi = 1'b0; qp_nsw = 1'b0;
    qp_int = 1'b0; qp_cmp = 1'b0; qp_zk = 1'b0; qp_fmt = w_fmt; qp_cw = w_cw; qp_sp = 3'd0; qp_spg = 1'b0;
    qp_sa = va_s; qp_ea = va_e; qp_ma = va_m; qp_az = w_ca[K_ZERO];
    qp_sb = vb_s; qp_eb = vb_e; qp_mb = vb_m[66:3]; qp_bz = w_cb[K_ZERO];
    case (qs)
    Q_TAB:                                      // CMPABS: |a| against |b| (two NaNs); CMP of the widened operands
        if (!tb_hit || tb_nan2) begin
            qp_cmp = 1'b1;
            if (tb_nan2) begin qp_sa = 1'b0; qp_sb = 1'b0; qp_az = 1'b0; qp_bz = 1'b0; end
        end else begin                          // the table's result: SP (a = the NaN to quiet; b = 0)
            qp_sp = tb_sp; qp_spg = tb_sg;
            qp_sa = tb_sg; qp_ea = 20'sd32767; qp_ma = tb_nb ? vb_m : va_m; qp_az = 1'b0;
            qp_sb = tb_sg; qp_eb = 20'sd32767; qp_mb = 64'd0; qp_bz = 1'b1;
        end
    Q_SP: begin                                 // two NaNs: the larger one quieted
        qp_sp = SP_QA; qp_spg = nsel ? w_b[79] : w_sa;
        qp_sa = qp_spg; qp_ea = 20'sd32767; qp_ma = nsel ? vb_m : va_m; qp_az = 1'b0;
        qp_sb = qp_spg; qp_eb = 20'sd32767; qp_mb = 64'd0; qp_bz = 1'b1;
    end
    Q_NA: begin                                 // NORM a: a + 0, normalized, unrounded
        qp_eb = va_e; qp_mb = 64'd0; qp_bz = 1'b1; qp_az = 1'b0;
    end
    Q_NB: begin                                 // NORM b
        qp_sa = vb_s; qp_ea = vb_e; qp_ma = vb_m; qp_eb = vb_e; qp_mb = 64'd0; qp_bz = 1'b1; qp_az = 1'b0;
    end
    Q_OP: begin                                 // OPADD / OPSUB / OPMUL (unrounded); FIST's RNDI; PREM's half PJ
        qp_mul = w_op == OP_MUL;
        qp_sb = w_sb;
        if (w_op == OP_FIST) begin
            qp_fin = 1'b1; qp_rndi = 1'b1; qp_raw = 1'b1; qp_rnd = 1'b1; qp_zk = 1'b1; qp_fmt = 2'd0;
            qp_cw = { w_cw[11:5], 2'b11, w_cw[2:0] };
            qp_sb = va_s; qp_eb = 20'sd16383; qp_mb = 64'd0; qp_bz = 1'b1;
        end
    end
    Q_PJ: begin                                 // PREM: r + 0, or b - r (rounded up); unrounded when small
        qp_rnd = !w_var; qp_zk = 1'b1; qp_bz = pj_bz; qp_az = 1'b0;
    end
    Q_FIN: begin                                // FIN: round va once (PREM's half mode with Q = 0: a, exactly)
        qp_fin = 1'b1; qp_raw = 1'b1; qp_rnd = 1'b1; qp_zk = 1'b1; qp_nsw = !w_um && !pm_nop;
        qp_fmt = (w_op == OP_SCALE || pm_nop) ? 2'd3 : w_fmt;
        if (pm_nop) qp_cw[4] = 1'b1;
        qp_sb = va_s; qp_eb = emin_of(qp_fmt, 1'b0); qp_mb = 64'd0; qp_bz = 1'b1; qp_az = va_m == 67'd0;
    end
    Q_INT: begin                                // INT: the rounded value -> integer
        qp_int = 1'b1; qp_raw = 1'b1; qp_rnd = 1'b1;
        qp_sa = w_t[79] && (w_fmt == 2'd3); qp_ea = 20'sd16446; qp_ma = 67'd0; qp_az = 1'b1;
        qp_sb = w_t[79]; qp_eb = $signed({ 5'd0, w_t[78:64] }); qp_mb = w_t[63:0]; qp_bz = 1'b0;
    end
    default: ;
    endcase
end
wire         d_in_v  = f_go || q_iss;
wire         dq      = q_busy;
fpu3n_dp #(.TW(TW + 5)) u_dp (.clk(clk), .rst_n(rst_n), .kill(kill), .in_v(d_in_v),
    .in_mul (dq ? qp_mul : s_op == OP_MUL),
    .in_rnd (dq ? qp_rnd : 1'b1),
    .in_raw (dq ? qp_raw : f_fin),
    .in_fin (dq ? qp_fin : f_fin),
    .in_rndi(dq ? qp_rndi : f_rndi),
    .in_nsw (dq ? qp_nsw : (f_fin && !f_rndi && !s_cw[4])),
    .in_int (dq ? qp_int : 1'b0),
    .in_cmp (dq ? qp_cmp : (s_op == OP_CMP || s_op == OP_UCMP)),
    .in_cvt (dq ? 1'b0 : f_cvt),
    .in_zk  (dq ? qp_zk : f_fin),
    .in_sp  (dq ? qp_sp : 3'd0),
    .in_spg (qp_spg),
    .in_fmt (dq ? qp_fmt : f_fmt),
    .in_cw  (dq ? qp_cw : f_rndi ? { s_cw[11:5], 2'b11, s_cw[2:0] } : s_cw),
    .in_sa  (dq ? qp_sa : f_cvt ? (f_fmt0 ? f_a[79] : f_a[63]) : f_a[79]),
    .in_ea  (dq ? qp_ea : f_ea),
    .in_ma  (dq ? qp_ma : f_cvt ? 67'd0 : { f_a[63:0], 3'b000 }),
    .in_az  (dq ? qp_az : ka == K_ZERO),
    .in_sb  (dq ? qp_sb : f_cvt ? (f_fmt0 ? f_a[79] : 1'b0) : f_fin ? f_a[79] : (s_b[79] ^ (s_op == OP_SUB))),
    .in_eb  (dq ? qp_eb : f_cvt ? f_ea : f_fin ? emin_of(f_fmt, f_rndi) : f_eb),
    .in_mb  (dq ? qp_mb : f_cvt ? f_a[63:0] : f_fin ? 64'd0 : s_b[63:0]),
    .in_bz  (dq ? qp_bz : f_fin || (!f_cvt && kb == K_ZERO)),
    .in_tag (dq ? { 5'b10000, w_tag } : { 1'b0, s_op == OP_CMP || s_op == OP_UCMP, l_dp, s_cw[1], s_dna || s_dnb, s_tag }),
    .pipe_busy(d_pbusy), .out_v(d_v), .out_tag(d_tag), .out_r(d_r), .out_wr(d_wr), .out_exc(d_exc), .out_c1(d_c1),
    .out_cc(d_cc), .out_ccw(d_ccw), .out_s(d_s), .out_e(d_e), .out_m(d_m), .pre_v(d_pre_v), .pre_tag(d_pre_tag));
wire         d_sq = d_v && d_tag[TW+4];         // a sequencer pass's result

// ---- the divider (DIV / SQRT: the bits the precision needs; PREM / PREM1: n + 1 quotient bits and the remainder)
wire [1:0]   w_rp = (w_fmt == 2'd1 || (w_fmt == 2'd0 && w_pc == 2'b00)) ? 2'd2 :
                    (w_fmt == 2'd2 || (w_fmt == 2'd0 && w_pc != 2'b11)) ? 2'd1 : 2'd0;
reg          xd_start;
wire         xd_done, xd_stk, xd_rnd;
wire [67:0]  xd_q;
wire [64:0]  xd_rem;
wire [1:0]   xd_op = (w_op == OP_SQRT) ? 2'd1 : (w_op == OP_PREM) ? 2'd2 : (w_op == OP_PREM1) ? 2'd3 : 2'd0;
wire [6:0]   xd_nq = (w_op == OP_PREM || w_op == OP_PREM1) ? w_scale[6:0] + 7'd1 :
                     (w_rp == 2'd2) ? 7'd26 : (w_rp == 2'd1) ? 7'd56 : 7'd68;
fpu3n_div u_div (.clk(clk), .rst_n(rst_n), .kill(kl), .start(xd_start), .op(xd_op), .na(va_m[66:3]), .nb(vb_m[66:3]),
    .xa0(va_e[0]), .nq(xd_nq), .done(xd_done), .q(xd_q), .stk(xd_stk), .rem(xd_rem), .rnd(xd_rnd));
wire [67:0]  xd_qa = (w_op == OP_PREM || w_op == OP_PREM1) ? xd_q :
                     (w_rp == 2'd2) ? { xd_q[25:0], 42'd0 } : (w_rp == 2'd1) ? { xd_q[55:0], 12'd0 } : xd_q;

always @(posedge clk) begin
    xd_start <= 1'b0;
    if (kl) begin
        qs <= Q_IDLE;
    end else case (qs)
    Q_IDLE: if (q_go) begin
        w_op <= s_op; w_cw <= s_cw; w_fmt <= s_fmt; w_scale <= s_scale; w_tag <= s_tag;
        w_a <= s_a; w_b <= s_b; w_ca <= 9'd1 << ka;
        w_cb <= (s_op == OP_ADD || s_op == OP_SUB || s_op == OP_MUL || s_op == OP_DIV || s_op == OP_PREM ||
                 s_op == OP_PREM1 || s_op == OP_CMP || s_op == OP_UCMP) ? (9'd1 << kb) : (9'd1 << K_ZERO);
        w_sa <= s_a[79]; w_sb <= s_b[79] ^ (s_op == OP_SUB); w_dn <= s_dna || s_dnb;
        w_var <= ka == K_LO || ka == K_DEN || kb == K_LO || kb == K_DEN;
        va_s <= s_a[79]; va_e <= s_a[78:64] == 15'd0 ? 20'sd1 : $signed({ 5'd0, s_a[78:64] }); va_m <= { s_a[63:0], 3'b000 };
        vb_s <= s_b[79]; vb_e <= s_b[78:64] == 15'd0 ? 20'sd1 : $signed({ 5'd0, s_b[78:64] }); vb_m <= { s_b[63:0], 3'b000 };
        t_q <= 64'd0; t_qrnd <= 1'b0; t_cc <= 3'b111; t_ccw <= 1'b0; pm_nop <= 1'b0;
        qs <= Q_TAB;
    end
    Q_TAB:
        if (tb_hit) begin                       // (the CMPABS pass, or the SP pass, issues now)
            t_wr <= tb_wr; t_exc <= tb_exc; t_cc <= tb_cc; t_ccw <= tb_ccw;
            qs <= tb_nan2 ? Q_NANW : Q_SPW;
        end else
            qs <= w_cmp ? Q_CMPW : Q_NA;        // (CMP: the compare pass issues now)
    Q_CMPW: if (d_sq) qs <= Q_IDLE;             // (the result leaves now: out_* below)
    Q_SP: qs <= Q_SPW;
    Q_SPW: if (d_sq) qs <= Q_IDLE;
    Q_NA: qs <= w_nna ? Q_NAW : Q_NB;
    Q_NAW: if (d_sq) begin va_s <= d_s; va_e <= d_e; va_m <= d_m; qs <= Q_NB; end
    Q_NB: qs <= w_nnb ? Q_NBW : Q_OP;
    Q_NBW: if (d_sq) begin vb_s <= d_s; vb_e <= d_e; vb_m <= d_m; qs <= Q_OP; end
    Q_OP:
        case (w_op)
        OP_ADD, OP_SUB, OP_MUL, OP_FIST: qs <= (w_op == OP_FIST) ? Q_RIW : Q_OPW;
        OP_DIV, OP_SQRT: begin xd_start <= 1'b1; qs <= Q_DIV; end
        OP_PREM, OP_PREM1:
            if (!w_scale[8]) begin xd_start <= 1'b1; qs <= Q_DIV; end
            else qs <= Q_HM;
        OP_SCALE: begin va_e <= va_e + $signed({ {2{w_scale[17]}}, w_scale }); qs <= Q_FIN; end
        default: qs <= Q_FIN;                   // ROUND (a normalized denormal)
        endcase
    Q_HM:                                       // (PREM half mode: the significand compare, registered)
            if (pm_gt) begin
                // half mode: Q = 1 (|a| > |b| / 2): the result b - a of the other sign
                t_qrnd <= 1'b1;
                va_s <= !w_sa; va_e <= vb_e; va_m <= vb_m; vb_s <= w_sa; vb_e <= va_e; vb_m <= va_m; pj_bz <= 1'b0;
                qs <= Q_PJ;
            end else begin
                pm_nop <= 1'b1; qs <= Q_FIN;    // (Q = 0: a itself, through an exact FIN)
            end
    Q_OPW: if (d_sq) begin va_s <= d_s; va_e <= d_e; va_m <= d_m; qs <= Q_FIN; end
    Q_DIV: if (xd_done) begin
        if (w_op == OP_DIV) begin
            va_s <= w_sx;
            if (xd_qa[67]) begin va_m <= { xd_qa[67:2], |xd_qa[1:0] | xd_stk }; va_e <= va_e - vb_e + 20'sd16383; end
            else           begin va_m <= { xd_qa[66:1], xd_qa[0] | xd_stk };    va_e <= va_e - vb_e + 20'sd16382; end
            qs <= Q_FIN;
        end else if (w_op == OP_SQRT) begin
            va_s <= 1'b0;
            va_m <= { xd_qa[67:2], |xd_qa[1:0] | xd_stk };
            va_e <= ((va_e - 20'sd16383) >>> 1) + 20'sd16383;
            qs <= Q_FIN;
        end else begin
            // the remainder: r + 0, or b - r (PREM1 rounded up: the other sign), at the remainder's exponent
            t_q <= xd_q[63:0]; t_qrnd <= xd_rnd;
            va_e <= w_scale[7] ? va_e - $signed({ 13'd0, pr_n }) : vb_e;
            vb_e <= w_scale[7] ? va_e - $signed({ 13'd0, pr_n }) : vb_e;
            if (xd_rnd) begin
                va_s <= !w_sa; va_m <= vb_m; vb_s <= w_sa; vb_m <= { xd_rem[64:1], 3'b000 }; pj_bz <= 1'b0;
            end else begin
                va_s <= w_sa; va_m <= { xd_rem[64:1], 3'b000 }; vb_s <= w_sa; vb_m <= 67'd0; pj_bz <= 1'b1;
            end
            qs <= Q_PJ;
        end
    end
    Q_PJ: qs <= Q_PJW;
    Q_PJW: if (d_sq) begin
        if (w_var) begin va_s <= d_s; va_e <= d_e; va_m <= d_m; qs <= Q_FIN; end
        else qs <= Q_IDLE;
    end
    Q_FIN: qs <= Q_FINW;
    Q_FINW: if (d_sq) qs <= Q_IDLE;
    Q_RIW: if (d_sq) begin                      // FIST: the rounded value; its PE / C1 held for INT
        w_t <= d_r; w_hpe <= d_exc[5]; w_hc1 <= d_c1 & d_exc[5];
        qs <= Q_INT;
    end
    Q_INT: qs <= Q_INTW;
    Q_NANW: if (d_sq) begin                     // two NaNs: the larger significand, a positive one on a tie
        nsel <= !(d_cc == 3'b000 || (d_cc == 3'b100 && !w_sa));
        qs <= Q_SP;
    end
    Q_INTW: if (d_sq) qs <= Q_IDLE;
    default: qs <= Q_IDLE;
    endcase
end

// LDF's own path: computed at issue, then 4 more cycles (the add path's latency: out_v 5 cycles after in_v)
reg  [79:0]  lp_r [0:4];
reg          lp_wr [0:4];
reg          lp_ie [0:4];
reg  [TW-1:0] lp_tag [0:4];
integer li;
always @(posedge clk) begin
    lp_v <= { lp_v[3:0], go && l_own && !kill };
    if (kill || !rst_n) lp_v <= 5'd0;
    lp_r[0]   <= l_emax ? { l_s, 15'h7FFF, 1'b1, l_frac[63] | (l_snan & s_cw[0]), l_frac[62:1] } :
                 l_ez   ? { l_s, 79'd0 } : { l_s, l_e, 1'b1, l_frac[63:1] };
    lp_wr[0]  <= !(l_snan && !s_cw[0]);
    lp_ie[0]  <= l_snan;
    lp_tag[0] <= s_tag;
    for (li = 1; li < 5; li = li + 1) begin
        lp_r[li] <= lp_r[li-1]; lp_wr[li] <= lp_wr[li-1]; lp_ie[li] <= lp_ie[li-1]; lp_tag[li] <= lp_tag[li-1];
    end
end

always @(posedge clk) begin
    if (kl) begin
        h_v <= 1'b0; h_vc <= 5'd0; mul_h <= 2'b00;
    end else begin
        mul_h <= { mul_h[0], f_go && s_op == OP_MUL };
        if (go) begin h_v <= 1'b0; h_vc <= 5'd0; end
        else if (in_v && !h_v) begin
            h_v <= 1'b1; h_vc <= 5'h1F; h_op <= in_op; h_a <= in_a; h_b <= in_b; h_cw <= in_cw; h_fmt <= in_fmt; h_den <= in_den;
            h_scale <= in_scale; h_tag <= in_tag;
        end
    end
end
// synthesis translate_off
always @(posedge clk) if (rst_n && h_vc !== {5{h_v}}) $display("[fpu3n_ex] ERROR %0t h_v copies %b != h_v %b", $time, h_vc, h_v);
// synthesis translate_on
assign pre_v   = (d_pre_v && !d_pre_tag[TW+4]) || lp_v[2];
assign pre_tag = lp_v[2] ? lp_tag[2] : d_pre_tag[TW-1:0];
assign rdy_add = !h_v;
assign rdy_mul = !h_v;
assign rdy_it  = !h_v;
assign idle    = !h_v && !q_busy && !d_pbusy && lp_v == 5'd0 && !d_v;

// ---- result: the datapath's one-pass results, LDF's, or the sequencer's last pass (never two at once)
wire         o_sp  = qs == Q_SPW, o_cmp = qs == Q_CMPW, o_int = qs == Q_INTW;
wire         o_seq = d_v && d_tag[TW+4] && (o_sp || o_cmp || o_int || qs == Q_FINW || (qs == Q_PJW && !w_var));
always @* begin
    out_v = (d_v && !d_tag[TW+4]) || lp_v[4] || o_seq;
    if (lp_v[4]) begin
        out_tag = lp_tag[4]; out_r = lp_r[4]; out_wr = lp_wr[4]; out_exc = { 5'd0, lp_ie[4] }; out_c1 = 1'b0;
        out_cc = 3'd0; out_ccw = 1'b0; out_q = 64'd0; out_qrnd = 1'b0;
    end else if (d_tag[TW+4]) begin             // the sequencer's (FIST: the sign of the BCD integer)
        out_tag = w_tag; out_r = { o_int ? w_t[79] : d_r[79], pm_pd ? 15'd0 : d_r[78:64], d_r[63:0] };
        out_wr  = o_sp ? t_wr : !o_cmp && d_wr;
        out_exc = o_sp ? t_exc : o_cmp ? w_de : o_int ? (d_exc[0] ? 6'd1 : { w_hpe, 5'd0 }) : (d_exc | w_de);
        out_c1  = (o_sp || o_cmp) ? 1'b0 : o_int ? (!d_exc[0] && w_hc1) : d_c1;
        out_cc  = o_cmp ? d_cc : t_cc; out_ccw = o_cmp || t_ccw;
        out_q   = t_q; out_qrnd = t_qrnd;
    end else begin
        out_tag = d_tag[TW-1:0]; out_r = d_r; out_c1 = d_c1; out_cc = d_cc; out_ccw = d_ccw; out_q = 64'd0;
        out_qrnd = 1'b0;
        out_exc = d_exc | { 4'd0, d_tag[TW+2] || d_tag[TW], 1'b0 };       // an LDF denormal / a denormal operand: DE
        out_wr  = d_wr && !(d_tag[TW+2] && !d_tag[TW+1]) && !d_tag[TW+3];  // (no write: DE unmasked; CMP / UCMP)
    end
end

endmodule
