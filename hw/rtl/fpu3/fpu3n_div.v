// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_div: FPU3N unit 3 (docs/CORE3_FPU.md, "fpu3n_div inside fpu3n_ex" / "fpu3n_div (as built)"). Develops the
// quotient / root bits and the remainder of DIV, SQRT, PREM and PREM1 for fpu3n_dp, which rounds. The outputs are
// exactly those of fpu3n_dp's radix-2 restoring loop (S_IT / S_IE0 / S_IE):
//   DIV / PREM / PREM1: q = floor(na 2^n / nb), n = nq - 1 (DIV: nq = 68); rem = 2 (na 2^n - nb q);
//                       stk = (rem != 0); rnd (PREM1) = rem >= nb && (rem != nb || q[0])
//   SQRT:               q = floor(sqrt(na 2^(71 + !xa0))) (68 bits); stk = (q^2 != na 2^(71 + !xa0))
//
// Method: radix-4 SRT, digits -2..2, one digit a cycle, carry-save residual (72 bits: 3 integer + 69 fraction bits).
//   Digit selection: one table for division and square root (sim/fpu3n_div/qsel_design.py: valid for d in [1/2, 1)
//   and for every square-root step) from the 7-bit estimate of 4w (3 integer + 4 fraction bits of ws + wc) and 4 bits
//   of the divisor (nb[62:59]) or of the partial root S (saturated: S >= 1 -> 15, S < 1/2 -> 0).
//   Division: w' = 4w - k d, d = nb / 2^64. Square root: w' = 4w - k (S + k 4^-(j+1) / 2) (residual halved);
//   S / SM = S - 4^-j by on-the-fly conversion (fraction aligned, the new digit's slot marked by M2), the k^2 term as
//   a pattern next to the slot. Digits also go into P (positive) / N (negative), integer aligned; q = P - N - (w < 0)
//   through the final adder. The first square-root digit (S0 = 3/4) comes from na's top bits at the start.
//   The adder (72 bits, two 36-bit halves in two cycles) gives the residual's sign / zero, then q; PREM: the
//   corrected remainder 2r = 2w + 2d (w < 0), and for PREM1 the sign / zero of 2r - d, through the same residual
//   registers (values are moved into ws through M2: "M2 <= R / 4", then ws <= M2 x 1 or x 2).
// Per bit: G1 (S / SM multiple, inverted for k > 0), G2 (divisor multiple or the square-root pattern, from M2), the
// 3:2 compressor (ws, wc, G1 ^ G2, kill), two on-the-fly LUTs (S, SM), the M2 load mux.
// Latency (start -> done), m = floor(nq / 2): DIV m + 6 (nq = 68: 40), PREM m + 11, PREM1 m + 16, SQRT m + 5 (+1 when
// xa0 = 0; nq = 68: 39 / 40). nq < 68 for DIV / SQRT (SQRT: even, >= 4) gives the top nq bits of the 68-bit result,
// right-aligned in q, with the bits below in stk (fewer cycles at precision 24 / 53; fpu3n_dp would shift q).
// Inputs na / nb / op / xa0 / nq: held from start until done (fpu3n_dp's w_na / w_nb / w_op / w_scale are); na also
// in the cycle before start (M2 loads na while idle, so start itself is the load step). Outputs hold from done until
// the next start; rem is valid for PREM / PREM1 only.
module fpu3n_div (
    input               clk,
    input               rst_n,
    input               kill,
    input               start,                  // one cycle; fpu3n_dp's slow FSM waits for done
    input       [1:0]   op,                     // 0 DIV, 1 SQRT, 2 PREM, 3 PREM1
    input       [63:0]  na,                     // significands, normalized (bit 63 = 1); SQRT uses na only
    input       [63:0]  nb,
    input               xa0,                    // SQRT: a's biased exponent bit 0 (odd: radicand na / 2)
    input       [6:0]   nq,                     // PREM: quotient bits (scale[6:0] + 1, 1..64); DIV / SQRT: 68 (or fewer)
    output reg          done,                   // one cycle
    output      [67:0]  q,
    output              stk,
    output      [64:0]  rem,
    output              rnd
);

localparam [4:0] S_IDLE = 5'd0, S_PRE = 5'd1, S_IT = 5'd2, S_P1L = 5'd3, S_P1H = 5'd4, S_CL1 = 5'd5, S_CL2 = 5'd6,
                 S_CC = 5'd7, S_P2L = 5'd8, S_P2H = 5'd9, S_RL1 = 5'd10, S_RL2 = 5'd11, S_RC = 5'd12, S_P3L = 5'd13,
                 S_P3H = 5'd14, S_QL = 5'd15, S_QH = 5'd16;
// G2 codes: divisor multiples (M2 = d) or the square-root patterns (M2 = the slot of digit j + 1, bits 68 - 2j and
// 67 - 2j; even bit = the digit's high bit)
localparam [2:0] C_ZERO = 3'd0, C_X1 = 3'd1, C_X2 = 3'd2, C_P1 = 3'd3, C_P2 = 3'd4, C_M1 = 3'd5, C_M2 = 3'd6;

reg  [4:0]  st;
reg  [5:0]  cnt;
reg         pre;                                // SQRT: one more kill step before the first iteration
reg         sq, pr, pr1;                        // SQRT, PREM / PREM1, PREM1
reg  [71:0] ws, wc;                             // residual, carry-save
reg  [71:0] M2;
reg  [69:0] S, SM;                              // partial root and root - 4^-j (bit i = 2^(i - 69)); PREM: rem
reg  [69:0] P, N;                               // digits (integer aligned)
reg  [71:0] R;                                  // adder result
reg         c36, negf, tneg, stkf, rndf, qp, m2ce;
reg  [1:0]  m2sel, fl;
reg  [5:0]  zl6, zh6;

// ------------------------------------------------------------------------------------------- digit selection
wire [6:0]  yh  = ws[69:63] + wc[69:63];        // 4w, 3 integer + 4 fraction bits (two's complement)
wire [3:0]  idx = sq ? (S[69] ? 4'd15 : !S[68] ? 4'd0 : S[67:64]) : nb[62:59];
reg  signed [7:0] m2, mm1;
always @* begin
    case (idx)
    4'd0:  begin m2 = 8'sd12; mm1 = -8'sd13; end
    4'd1:  begin m2 = 8'sd13; mm1 = -8'sd13; end
    4'd2:  begin m2 = 8'sd14; mm1 = -8'sd14; end
    4'd3:  begin m2 = 8'sd14; mm1 = -8'sd15; end
    4'd4:  begin m2 = 8'sd15; mm1 = -8'sd15; end
    4'd5:  begin m2 = 8'sd16; mm1 = -8'sd16; end
    4'd6:  begin m2 = 8'sd16; mm1 = -8'sd17; end
    4'd7:  begin m2 = 8'sd18; mm1 = -8'sd18; end
    4'd8:  begin m2 = 8'sd18; mm1 = -8'sd18; end
    4'd9:  begin m2 = 8'sd18; mm1 = -8'sd20; end
    4'd10: begin m2 = 8'sd20; mm1 = -8'sd20; end
    4'd11: begin m2 = 8'sd20; mm1 = -8'sd20; end
    4'd12: begin m2 = 8'sd20; mm1 = -8'sd22; end
    4'd13: begin m2 = 8'sd22; mm1 = -8'sd22; end
    4'd14: begin m2 = 8'sd22; mm1 = -8'sd22; end
    default: begin m2 = 8'sd22; mm1 = -8'sd24; end
    endcase
end
wire signed [7:0] ys = { yh[6], yh };
wire        ge2 = ys >= m2;
wire        ge1 = ys >= (idx >= 4'd7 ? 8'sd6 : 8'sd4);
wire        ge0 = ys >= (idx[3] ? -8'sd7 : -8'sd5);
wire        gem = ys >= mm1;
// k = ge2 + ge1 + ge0 + gem - 2
wire        k_pos = ge1;                        // k > 0
wire        k_neg = !ge0;                       // k < 0
wire        k_two = ge2 || !gem;                // |k| = 2
wire        k_zero = ge0 && !ge1;

// ------------------------------------------------------------------------------------------- step controls
reg         kl, g_inv, g_x2, cin;
reg  [2:0]  code;
always @* begin
    kl = 1'b1; g_inv = 1'b0; g_x2 = 1'b0; cin = 1'b0; code = C_ZERO;
    case (st)
    S_IDLE: if (start) begin kl = 1'b0; code = ((op == 2'd1) ? xa0 : nq[0]) ? C_X2 : C_X1; end   // ws <= na (x 1 / x 2)
    S_IT: begin
        kl = k_zero; g_inv = k_pos; g_x2 = k_two; cin = k_pos;
        if (sq) code = k_pos ? (k_two ? C_P2 : C_P1) : (k_two ? C_M2 : C_M1);
        else    code = k_two ? C_X2 : C_X1;
    end
    S_CL2:  begin kl = 1'b0; code = C_X2; end                       // ws <= w / 2
    S_CC:   begin kl = !negf; code = C_X2; end                      // 2w + 2d (w < 0)
    S_RL2:  begin kl = 1'b0; code = C_X1; end                       // ws <= r / 2
    S_RC:   begin kl = 1'b0; code = C_X1; g_inv = 1'b1; cin = 1'b1; end   // 2r - d
    default: ;
    endcase
end

// ------------------------------------------------------------------------------------------- residual step
// G1: k S or k SM (S multiple; inverted for k > 0), G2: divisor multiple / square-root pattern
wire [71:0] s_x  = { 2'b00, S }, sm_x = { 2'b00, SM };
wire [71:0] s_x2 = { s_x[70:0], 1'b0 }, sm_x2 = { sm_x[70:0], 1'b0 };
(* keep = "true" *) wire [71:0] g1 = g_inv ? ~(g_x2 ? s_x2 : s_x) : (g_x2 ? sm_x2 : sm_x);
wire [71:0] m_up = { M2[70:0], 1'b0 };          // M2[i-1]
wire [71:0] m_dn = { 1'b0, M2[71:1] };          // M2[i+1]
wire [71:0] ev   = { 36{2'b01} };               // even bit positions
reg  [71:0] g2r;
(* keep = "true" *) wire [71:0] g2 = g2r;
always @* begin
    case (code)
    C_X1:    g2r = M2;
    C_X2:    g2r = m_up;
    C_P1:    g2r = m_dn & ev;
    C_P2:    g2r = M2 & ev;
    C_M1:    g2r = M2 | (m_dn & ev);
    C_M2:    g2r = (M2 & ev) | (m_up & ~ev);
    default: g2r = 72'd0;
    endcase
end
// 3:2 compressor of 4ws, 4wc and (kill ? 0 : G1 ^ G2): sum and carry of a bit in one LUT6_2 (five shared inputs)
wire [71:0] ca   = { ws[69:0], 2'b00 }, cb = { wc[69:0], 2'b00 };
wire [71:0] csum, cc;
genvar gb;
generate for (gb = 0; gb < 72; gb = gb + 1) begin : csa
    fpu3n_div_csa u (.a(ca[gb]), .b(cb[gb]), .g1(g1[gb]), .g2(g2[gb]), .kl(kl), .s(csum[gb]), .c(cc[gb]));
end endgenerate
wire [71:0] ccar = { cc[70:0], cin };

// ------------------------------------------------------------------------------------------- start values
// SQRT: first digit k1 from trunc(2x) (x = na 2^-65 / 2^-64): S1 = 3/4 + k1 / 4; ws = 2x after the kill steps;
// wc = 2 w_s[1] - ... = -9/8 - 3 k1 / 4 - k1^2 / 8, put in scaled by 1/4 (xa0 = 1: one kill step) or 1/16 (two)
wire [4:0]  v2x = xa0 ? { 1'b0, na[63:60] } : na[63:59];
wire        k1p = v2x >= 5'd24, k1n = v2x <= 5'd10;
wire [71:0] cw0 = k1p ? -(72'd1 << 66) : k1n ? -(72'd1 << 64) : -(72'd9 << 62);   // C / 16
wire [71:0] cw1 = k1p ? -(72'd1 << 68) : k1n ? -(72'd1 << 66) : -(72'd9 << 64);   // C / 4
wire [69:0] s1  = k1p ? (70'd1 << 69) : k1n ? (70'd1 << 68) : (70'd3 << 67);
wire [69:0] sm1 = k1p ? (70'd3 << 67) : k1n ? (70'd1 << 67) : (70'd1 << 68);

// ------------------------------------------------------------------------------------------- on-the-fly S / SM
// S[j+1] = (k >= 0 ? S : SM) with the digit (k mod 4) in the slot; SM[j+1] = (k > 0 ? S : SM) with (k - 1 mod 4)
reg         sel_s, sel_m;
reg  [1:0]  cb_s, cb_m;                         // the slot's { high, low } bits
always @* begin
    sel_s = k_neg; sel_m = !k_pos;
    case ({ k_pos, k_neg, k_two })
    3'b101:  begin cb_s = 2'b10; cb_m = 2'b01; end    // 2
    3'b100:  begin cb_s = 2'b01; cb_m = 2'b00; end    // 1
    3'b010:  begin cb_s = 2'b11; cb_m = 2'b10; end    // -1
    3'b011:  begin cb_s = 2'b10; cb_m = 2'b01; end    // -2
    default: begin cb_s = 2'b00; cb_m = 2'b11; end    // 0
    endcase
    if (st == S_QH) begin sel_s = 1'b0; sel_m = 1'b1; cb_s = 2'b11; cb_m = 2'b00; end   // PREM: S <= M2 (= rem)
end
wire [69:0] cbs_v = { 35{ cb_s[0], cb_s[1] } }, cbm_v = { 35{ cb_m[0], cb_m[1] } };   // even bit: high
wire [69:0] s_nx  = (M2[69:0] & cbs_v) | (~M2[69:0] & (sel_s ? SM : S));
wire [69:0] sm_nx = (M2[69:0] & cbm_v) | (~M2[69:0] & (sel_m ? SM : S));

// ------------------------------------------------------------------------------------------- final adder
// (timing) operand select / carry-in from flops; zero tests as six 6-bit groups per half, combined a cycle later
// (area) one LUT a bit: the propagate (x ^ y) and the generate input (x) of a CARRY4 chain share their inputs
wire [71:0] ax = qp ? { 2'b00, P } : ws;
wire [71:0] ay = qp ? { 2'b11, ~N } : wc;
wire [71:0] a_p = ax ^ ay;
wire [36:0] a_lo;
wire [35:0] a_hi;
wire        a_hco;
fpu3n_div_add36 u_alo (.p(a_p[35:0]), .di(ax[35:0]), .ci(qp & !negf), .s(a_lo[35:0]), .co(a_lo[36]));
fpu3n_div_add36 u_ahi (.p(a_p[71:36]), .di(ax[71:36]), .ci(c36), .s(a_hi), .co(a_hco));
function [5:0] grp6(input [35:0] v);
    integer gi;
    for (gi = 0; gi < 6; gi = gi + 1) grp6[gi] = |v[6*gi +: 6];
endfunction
wire        a_zero = zl6 == 6'd0 && zh6 == 6'd0;   // (the last adder result)

// ------------------------------------------------------------------------------------------- sequence
reg  [4:0]  nst;
always @* begin
    nst = st;
    case (st)
    S_IDLE: if (start) nst = (op == 2'd1) ? S_PRE : S_IT;
    S_PRE:  if (!pre) nst = S_IT;
    S_IT:   if (cnt == { 4'd0, sq, 1'b0 }) nst = S_P1L;      // nq / 2 + 1 steps (DIV, PREM), nq / 2 - 1 (SQRT)
    S_P1L:  nst = S_P1H;
    S_P1H:  nst = pr ? S_CL1 : S_QL;
    S_CL1:  nst = S_CL2;
    S_CL2:  nst = S_CC;
    S_CC:   nst = S_P2L;
    S_P2L:  nst = S_P2H;
    S_P2H:  nst = pr1 ? S_RL1 : S_QL;
    S_RL1:  nst = S_RL2;
    S_RL2:  nst = S_RC;
    S_RC:   nst = S_P3L;
    S_P3L:  nst = S_P3H;
    S_P3H:  nst = S_QL;
    S_QL:   nst = S_QH;
    S_QH:   nst = S_IDLE;
    default: nst = S_IDLE;
    endcase
    if (kill || !rst_n) nst = S_IDLE;
end
wire        lstate = st == S_P1L || st == S_P2L || st == S_P3L || st == S_QL;
wire        hstate = st == S_P1H || st == S_P2H || st == S_P3H || st == S_QH;
wire        w_ce   = (st == S_IDLE && start) || st == S_PRE || st == S_IT || st == S_CL2 || st == S_CC ||
                     st == S_RL2 || st == S_RC;
wire        w_clr  = (st == S_IDLE && !start) || st == S_CL1 || st == S_RL1 || st == S_QL || st == S_QH;
wire        sq_go  = st == S_IDLE && start && op == 2'd1;
// M2 sources: 0 na (idle: the load step at start), 1 d, 2 R / 4, 3 M2 >> 2 (square-root slot)
wire [1:0]  m2s    = (st == S_IDLE) ? { 1'b0, start } : m2sel;
wire        m2e    = (st == S_IDLE) || m2ce;
always @(posedge clk) begin
    done <= 1'b0;
    st <= nst;
    // registered decodes for the next state
    qp    <= nst == S_QL || nst == S_QH;
    m2ce  <= nst == S_CL1 || nst == S_RL1 || nst == S_QL || nst == S_CL2 || nst == S_RL2 || (nst == S_IT && (st == S_IDLE ? sq_go : sq));
    m2sel <= (nst == S_CL2 || nst == S_RL2) ? 2'd1 : (nst == S_IT) ? 2'd3 : 2'd2;
    // residual
    if (w_clr) begin ws <= 72'd0; wc <= 72'd0; end
    else if (w_ce) begin
        ws <= csum;
        wc <= ccar | (sq_go ? (xa0 ? cw1 : cw0) : 72'd0);   // (ccar = 0 in the load step)
    end
    // M2
    if (sq_go) M2 <= 72'd3 << 65;
    else if (m2e) case (m2s)
        2'd0: M2 <= { 6'd0, na, 2'b00 };
        2'd1: M2 <= { 3'd0, nb, 5'd0 };
        2'd2: M2 <= { R[71], R[71], R[71:2] };
        default: M2 <= { 2'b00, M2[71:2] };
    endcase
    // partial root, digits
    if (st == S_IDLE && start) begin
        S  <= (op == 2'd1) ? s1 : 70'd0;
        SM <= (op == 2'd1) ? sm1 : 70'd0;
        P  <= (op == 2'd1) ? { 67'd0, k1p ? 3'd4 : k1n ? 3'd2 : 3'd3 } : 70'd0;
        N  <= 70'd0;
    end else begin
        if ((st == S_IT && sq) || (st == S_QH && pr)) begin S <= s_nx; SM <= sm_nx; end
        if (st == S_IDLE) SM <= 70'd0;          // (G1 = SM in the load step)
        if (st == S_IT) begin
            P <= { P[67:0], k_pos & k_two, k_pos & !k_two };
            N <= { N[67:0], k_neg & k_two, k_neg & !k_two };
        end
    end
    // adder: halves in two cycles; flags a cycle later
    if (lstate) begin
        c36 <= a_lo[36]; zl6 <= grp6(a_lo[35:0]);
        if (st != S_P3L) R[35:0] <= a_lo[35:0];
    end
    if (hstate) begin
        zh6 <= grp6(a_hi);
        if (st != S_P3H) R[71:36] <= a_hi;
    end
    if (st == S_P1H) negf <= a_hi[35];
    if (st == S_P3H) tneg <= a_hi[35];
    fl <= (st == S_P1H) ? 2'd1 : (st == S_P2H) ? 2'd2 : (st == S_P3H) ? 2'd3 : 2'd0;
    if (fl == 2'd1 || fl == 2'd2) stkf <= !a_zero;
    if (fl == 2'd3) rndf <= !tneg && (!a_zero || (P[0] ^ N[0] ^ negf));
    // sequence
    case (st)
    S_IDLE: if (start) begin
        sq <= op == 2'd1; pr <= op[1]; pr1 <= op == 2'd3; rndf <= 1'b0;
        cnt <= { 1'b0, nq[6:1] };
        pre <= !xa0;
    end
    S_PRE:  pre <= 1'b0;
    S_IT:   cnt <= cnt - 6'd1;
    S_QH:   done <= 1'b1;
    default: ;
    endcase
    if (kill || !rst_n) done <= 1'b0;
end

assign q   = R[67:0];
assign stk = stkf;
assign rem = S[67:3];
assign rnd = rndf;

endmodule

// One bit of the residual's 3:2 compressor: s / c = sum / majority of a, b and (kl ? 0 : g1 ^ g2). Synthesis: one
// LUT6_2 (O5 sum, O6 carry); simulation: the same function.
module fpu3n_div_csa (input a, b, g1, g2, kl, output s, c);
wire g = !kl && (g1 ^ g2);
`ifdef SYNTHESIS
(* DONT_TOUCH = "yes" *) LUT6_2 #(.INIT(64'h88888EE8_66666996)) l (.O5(s), .O6(c), .I0(a), .I1(b), .I2(g1), .I3(g2), .I4(kl),
                                                                   .I5(1'b1));
`else
assign s = a ^ b ^ g;
assign c = (a & b) | (a & g) | (b & g);
`endif
endmodule

// 36-bit adder from propagate / generate-input bits: CARRY4 primitives in synthesis (the LUTs in front stay one a bit),
// the same sum in simulation
module fpu3n_div_add36 (
    input       [35:0]  p,                      // x ^ y
    input       [35:0]  di,                     // x
    input               ci,
    output      [35:0]  s,
    output              co
);
`ifdef SYNTHESIS
wire [36:0] c;
assign c[0] = ci;
genvar k;
generate for (k = 0; k < 9; k = k + 1) begin : ch
    wire [3:0] c4;
    CARRY4 cy (.CO(c4), .O(s[4*k +: 4]), .CI(k == 0 ? 1'b0 : c[4*k]), .CYINIT(k == 0 ? ci : 1'b0), .DI(di[4*k +: 4]),
               .S(p[4*k +: 4]));
    assign c[4*k+4] = c4[3];
end endgenerate
assign co = c[36];
`else
assign { co, s } = { 1'b0, p } + { di & ~p, 1'b0 } + { 36'd0, ci };
`endif
endmodule
