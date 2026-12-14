// x87 arithmetic core: 80-bit extended add, subtract, multiply, divide, square root,
// with the x87 rules for special values, precision control, rounding and exceptions.
//
// Operands and result are in the 80-bit register format: { sign, exponent[14:0],
// significand[63:0] } with an explicit integer bit (significand[63]).
//   op 0 ADD  r = a + b        op 2 MUL  r = a * b        op 4 SQRT r = sqrt(a)
//      1 SUB  r = a - b           3 DIV  r = a / b           5 ROUND  r = a in format fmt
//                                                            6 RNDINT r = a rounded to an integer
//                                                            7 RNDINT, no denormal-operand
//                                                              check (FIST)
//                                                            8 SCALE  r = a * 2^scale (FSCALE)
//      9 PREM   partial remainder of a / b (FPREM, FPREM1, the trig reduction): the
//               quotient is truncated; 10 PREM1: rounded to nearest even. The caller
//               gives finite nonzero operands with b's exponent at most one above a's,
//               scale[6:0] = n (n + 1 quotient bits: the exponent difference, or less
//               for a partial remainder, scale[7] = 1: then the remainder's exponent is
//               a's - n), fmt 3 and a control word with UE / DE masked (the result is
//               exact). r = a - Q * b with a's sign (PREM1 rounded up: inverted); q =
//               the truncated quotient (its low 64 bits), qrnd = Q is q + 1. scale[8] = 1
//               (PREM1, b's exponent one above a's): Q = 1 when |a| > |b| / 2, else r = a.
// fmt (ROUND, and the result of every other op): 0 extended (precision control from cw),
//   1 single, 2 double, 3 extended with 64-bit precision whatever precision control says. With fmt 1 / 2 the result is the memory format in r[31:0] /
//   r[63:0], and an unmasked overflow or underflow leaves it unwritten (wr = 0), as an
//   x87 store to memory does.
// cw: the control word (masks [5:0], precision control [9:8], rounding control [11:10]).
// Results, when done pulses:
//   r      the result (valid when wr)
//   wr     the destination is written: not when an unmasked invalid-operation, denormal
//          or zero-divide exception stops the instruction
//   exc    { PE, UE, OE, ZE, DE, IE } as for the status word (status bits 5..0)
//   c1     status C1: the significand was rounded up (only meaningful with PE)
//
// Internally a finite value is s, a signed exponent e (biased by 16383, may go below 1
// for denormals) and a normalized 64-bit significand. Rounding works on a 67-bit
// significand M[66:0] (M[66] = integer bit, M[2:0] = guard, round, sticky).
module fpu_arith #(
    parameter EXT_MUL = 0                       // 1: the product comes from outside (fpu_fpipe's multiplier, shared)
) (
    input               clk,
    input               rst_n,
    input               start,
    input       [3:0]   op,
    input signed [17:0] scale,                  // SCALE: power of two to apply
    input       [1:0]   den,                    // { b, a } came from a denormal single / double
                                                // (normal in extended): report DE for it
    input       [79:0]  a,
    input       [79:0]  b,
    input       [15:0]  cw,
    input       [1:0]   fmt,
    output reg          done,
    output reg  [79:0]  r,
    output reg          wr,
    output reg  [5:0]   exc,
    output reg          c1,
    output      [63:0]  q_o,                    // PREM: the quotient (truncated)
    output reg          qrnd,                   // PREM1: the quotient is q_o + 1
    // (EXT_MUL) the shared multiplier: mul_a_o * mul_b_o is captured while mul_use is high and arrives on p3_i
    // 3 cycles later (as p3 below); unused with EXT_MUL = 0
    output      [63:0]  mul_a_o,
    output      [63:0]  mul_b_o,
    output              mul_use,
    input       [127:0] p3_i
);

localparam OP_ADD = 4'd0, OP_SUB = 4'd1, OP_MUL = 4'd2, OP_DIV = 4'd3, OP_SQRT = 4'd4,
           OP_ROUND = 4'd5, OP_RNDINT = 4'd6, OP_RNDINT_ND = 4'd7, OP_SCALE = 4'd8,
           OP_PREM = 4'd9, OP_PREM1 = 4'd10;
localparam [79:0] INDEFINITE = { 1'b1, 15'h7FFF, 64'hC000_0000_0000_0000 };
// (area, 5 Dec 2026) the result r is written in ~30 places with a dozen kinds of value: each names its kind and sign
// (rput) and one flat mux at the end of the clock builds it - not an 80-bit priority chain over every site.
localparam [3:0] K_IND = 4'd0, K_NA = 4'd1, K_NB = 4'd2, K_INF = 4'd3, K_ZERO = 4'd4, K_ONE = 4'd5, K_AR = 4'd6,
                 K_MAX = 4'd7, K_OVF = 4'd8, K_UNF = 4'd9, K_RND = 4'd10, K_P32 = 4'd11, K_P64 = 4'd12;
reg        r_we, r_sg;
reg [3:0]  r_k;
// (area, 5 Dec 2026) the result exponent: one three-input adder p + q + k for the states that set it (was one adder
// each); SQRT's halving stays on its own
reg               re_we;
reg signed [19:0] re_p, re_q, re_k;
task rex(input signed [19:0] p, input signed [19:0] q, input signed [19:0] k);
    begin re_we = 1'b1; re_p = p; re_q = q; re_k = k; end
endtask
task rput(input [3:0] k, input sg);
    begin r_we = 1'b1; r_k = k; r_sg = sg; end
endtask

// ================================================================ operand classification
function [6:0] lzc64(input [63:0] v);
    integer i;
    begin
        lzc64 = 7'd64;
        for (i = 0; i < 64; i = i + 1) if (v[i]) lzc64 = 7'd63 - i[6:0];
    end
endfunction

// classes
localparam C_ZERO = 3'd0, C_FIN = 3'd1, C_INF = 3'd2, C_QNAN = 3'd3, C_SNAN = 3'd4, C_BAD = 3'd5;

wire [14:0] ea_f = a[78:64], eb_f = b[78:64];
wire [63:0] ma_f = a[63:0],  mb_f = b[63:0];

function [2:0] cls(input [14:0] e, input [63:0] m);
    begin
        if (e == 15'h7FFF) begin
            if (!m[63])                      cls = C_BAD;     // pseudo-infinity / pseudo-NaN
            else if (m[62:0] == 63'd0)       cls = C_INF;
            else if (m[62])                  cls = C_QNAN;
            else                             cls = C_SNAN;
        end else if (e == 15'd0)             cls = (m == 64'd0) ? C_ZERO : C_FIN;   // denormal
        else if (!m[63])                     cls = C_BAD;     // unnormal
        else                                 cls = C_FIN;
    end
endfunction

// ================================================================ state
localparam S_IDLE = 4'd0, S_SPECIAL = 4'd1, S_ADD = 4'd2, S_ADDN = 4'd3, S_MUL = 4'd4,
           S_DIV = 4'd5, S_SQRT = 4'd6, S_ITER_END = 4'd7, S_RND = 4'd8, S_RND2 = 4'd9,
           S_OUT = 4'd10, S_PACK = 4'd11, S_NORMB = 4'd12;

reg [3:0]   state;
reg [3:0]   opr;
reg signed [17:0] scr;
reg [15:0]  cwr;
reg [1:0]   fmtr;
reg [79:0]  ar, br;
reg [2:0]   ca, cb;
reg         sa, sb;
reg signed [17:0] xa, xb;                       // unpacked exponents (biased, signed)
reg [63:0]  na, nb;                             // normalized significands
reg         dnorm;                              // a denormal operand

// pre-round result
reg         rs;
reg signed [19:0] re;
reg [66:0]  rm;

// iteration
reg [6:0]   it;
reg [69:0]  rem;                                // division / square-root partial remainder
reg [67:0]  q;                                  // quotient / root bits
reg [133:0] rad;                                // square root radicand (2 bits per step)
assign q_o = q[63:0];

// multiplier (pipelined so it maps onto DSP blocks)
reg [63:0]  mul_a, mul_b;
wire [127:0] p3;
assign mul_a_o = mul_a; assign mul_b_o = mul_b;
assign mul_use = state == S_MUL && it == 7'd0;   // (the cycle p1 takes mul_a * mul_b)
generate if (EXT_MUL) begin : g_xmul
    assign p3 = p3_i;
end else begin : g_mul
    reg [127:0] p1, p2, p3r;
    always @(posedge clk) begin
        p1 <= mul_a * mul_b;
        p2 <= p1;
        p3r <= p2;
    end
    assign p3 = p3r;
end endgenerate

wire        im = cwr[0], dm = cwr[1], zm = cwr[2], om = cwr[3], um = cwr[4];
wire [1:0]  pc = cwr[9:8];
wire [1:0]  rc = cwr[11:10];

// add / subtract
reg         eff_sub;
reg [67:0]  sum;
reg signed [17:0] sum_e;

// ================================================================ rounding (combinational on rs/re/rm)
// Per format: L = lsb position of the kept significand within rm, emin / emax = the
// smallest / largest normal exponent (biased by 16383). RNDINT keeps the integer part:
// L from the exponent (S_SPECIAL takes |a| < 1 and |a| >= 2^63 itself).
// Two stages: S_RND registers the precision, the underflow test and the denormalizing
// shift (rs / re / rm are stable from S_RND on), S_RND2 rounds from those registers.
wire signed [19:0] ue = re - 20'sd16383;
reg  [6:0]  L_c;
reg  signed [19:0] emin_c, emax_c;
always @* begin
    if (opr == OP_RNDINT || opr == OP_RNDINT_ND) begin
        L_c = 7'd66 - ue[6:0]; emin_c = -20'sd100000; emax_c = 20'sd32766;
    end else case (fmtr)
        2'd1:    begin L_c = 7'd43; emin_c = 20'sd16257; emax_c = 20'sd16510; end
        2'd2:    begin L_c = 7'd14; emin_c = 20'sd15361; emax_c = 20'sd17406; end
        2'd3:    begin L_c = 7'd3;  emin_c = 20'sd1;     emax_c = 20'sd32766; end
        default: begin
            L_c = (pc == 2'b00) ? 7'd43 : (pc == 2'b11) ? 7'd3 : 7'd14;
            emin_c = 20'sd1; emax_c = 20'sd32766;
        end
    endcase
end
wire       tiny_c = (re < emin_c);
// unmasked underflow, but even the +24576 exponent wrap stays below the range (only FSCALE
// gets that far): the x87 answers +-0 (UE, PE, C1 = 0) whatever the rounding
wire       uwrap_c = !um && (fmtr == 2'd0 || fmtr == 2'd3) && (re + 20'sd24576 < 20'sd1);
// masked underflow: denormalize first (shift right by emin - re, keeping a sticky bit)
wire [19:0] dsh_w = emin_c - re;
wire [6:0]  dsh = (tiny_c && um) ? ((dsh_w > 20'd67) ? 7'd67 : dsh_w[6:0]) : 7'd0;
wire [66:0] lost_mask = (dsh == 7'd0) ? 67'd0 : ({67{1'b1}} >> (7'd67 - dsh));
reg  [6:0]  L;
reg  signed [19:0] emin, emax;
reg         tiny, uwrap;
reg  [66:0] dm_m;
reg  [66:0] lmask, lone;                        // (timing) the masks of L, registered with it
// (#53) rq: the result in rs / re / rm is not tiny - nothing to denormalize, so S_RND2 rounds rm itself and S_RND is
// skipped (L / lmask / lone only depend on the operation and the control word: registered since the start). Set by
// add / subtract and multiply; every other way into S_RND clears it
reg         rq;
wire [66:0] dm_e    = rq ? rm : dm_m;
wire        tiny_e  = !rq && tiny;
wire        uwrap_e = !rq && uwrap;
always @(posedge clk) begin
    L <= L_c; emin <= emin_c; emax <= emax_c; tiny <= tiny_c; uwrap <= uwrap_c;
    dm_m <= (rm >> dsh) | { 66'd0, |(rm & lost_mask) };
    lmask <= {67{1'b1}} << L_c;                 // kept bits
    lone  <= 67'd1 << L_c;                      // the lsb kept
end
// round at L (L >= 3)
// (T59) carry-select: the kept bits and the kept bits + 1 ulp for both inputs (rm, rq; dm_m), from registers, beside
// the round / sticky reductions; rq and inc only choose. Was rq -> input select -> reductions -> inc -> the 68-bit
// increment's carry-in -> rcarry -> exponent / exceptions -> r (-0.60 ns at 58.8 MHz).
function rinc(input [66:0] m, input [1:0] rcm, input sgn, input [66:0] lm, input [66:0] lo);
    reg rb, sb, lb;
    begin
        rb = |(m & (lo >> 1)); sb = |(m & (~lm >> 1)); lb = |(m & lo);
        case (rcm)
            2'b00:   rinc = rb & (sb | lb);             // nearest even
            2'b01:   rinc = (rb | sb) & sgn;            // toward -inf
            2'b10:   rinc = (rb | sb) & !sgn;           // toward +inf
            default: rinc = 1'b0;                       // toward zero
        endcase
    end
endfunction
wire [67:0] rbase_q = { 1'b0, rm & lmask };
wire [67:0] rbase_d = { 1'b0, dm_m & lmask };
wire [67:0] rup_q   = rbase_q + { 1'b0, lone };
wire [67:0] rup_d   = rbase_d + { 1'b0, lone };
wire        inc_q   = rinc(rm, rc, rs, lmask, lone);
wire        inc_d   = rinc(dm_m, rc, rs, lmask, lone);
wire        rbit   = |(dm_e & (lone >> 1));
wire        sbit   = |(dm_e & (~lmask >> 1));
wire        inexact = rbit | sbit;
wire        inc    = rq ? inc_q : inc_d;
wire [67:0] rounded = rq ? (inc_q ? rup_q : rbase_q) : (inc_d ? rup_d : rbase_d);
wire        rcarry  = rounded[67];
wire [66:0] rmant   = rcarry ? rounded[67:1] : rounded[66:0];
// a denormalized result keeps exponent field 0 (J = 0) until S_PACK, or emin once rounding
// carried it back to a normal value
wire        dnm  = tiny_e && um;                // a denormalized result
// (timing: the exponent tests do not wait for the rounding carry - rcarry selects between
// precomputed results)
wire signed [19:0] re_p1 = re + 20'sd1;
wire signed [19:0] rexp = dnm ? (rmant[66] ? emin : 20'sd0) : (rcarry ? re_p1 : re);
wire        ovf  = !dnm && (re > emax || (rcarry && re == emax));
// overflow, masked: infinity or the largest finite value of this precision
wire        ovf_inf = (rc == 2'b00) || (rc == 2'b01 && rs) || (rc == 2'b10 && !rs);
wire [63:0] rmant_ones = (L == 7'd43) ? { 24'hFFFFFF, 40'd0 } :
                         (L == 7'd3)  ? 64'hFFFF_FFFF_FFFF_FFFF : { 53'h1F_FFFF_FFFF_FFFF, 11'd0 };
// unmasked overflow / underflow: the exponent is wrapped by 24576 (3 * 2^13)
wire signed [19:0] exp_ovf_adj = rcarry ? re_p1 - 20'sd24576 : re - 20'sd24576;   // (= rexp - 24576 when ovf)
wire signed [19:0] exp_unf_adj = rexp + 20'sd24576;
// unmasked overflow beyond the wrap too (FSCALE): +-infinity (OE, PE, C1 = 1) whatever the
// rounding
wire signed [19:0] re_w = re - 20'sd24576;
wire        owrap = (fmtr == 2'd0 || fmtr == 2'd3) && (re_w > emax || (rcarry && re_w == emax));

// (#53) the fast path's tests, on the inputs (registers in fpu.v)
wire        fast_ab = (op == OP_ADD || op == OP_SUB || op == OP_MUL) && den == 2'b00 &&
                      ea_f != 15'd0 && ea_f != 15'h7FFF && ma_f[63] && eb_f != 15'd0 && eb_f != 15'h7FFF && mb_f[63];
wire        fast_swap = eb_f > ea_f || (eb_f == ea_f && mb_f > ma_f);

// (area, 5 Dec 2026) one normalizer for both operands (was two 64-bit leading-zero counts and shifters): a in S_IDLE,
// b - only when its significand is not normalized (denormal / unnormal: rare) - in S_NORMB, one cycle later
wire [63:0] nm_in = (state == S_IDLE) ? ma_f : br[63:0];
wire [6:0]  nm_z  = lzc64(nm_in);
wire [63:0] nm_v  = nm_in << nm_z;

// ================================================================ main FSM
integer k;
always @(posedge clk) begin
    done <= 1'b0;
    r_we = 1'b0; r_k = K_IND; r_sg = 1'b0;
    re_we = 1'b0; re_p = 20'sd0; re_q = 20'sd0; re_k = 20'sd0;
    if (!rst_n) begin
        state <= S_IDLE;
    end else case (state)
    S_IDLE: if (start) begin
        opr <= op; cwr <= cw; ar <= a; br <= b; scr <= scale;
        // RNDINT: integer precision; SCALE: 64-bit whatever precision control says
        fmtr <= (op == OP_RNDINT || op == OP_RNDINT_ND) ? 2'd0 : (op == OP_SCALE) ? 2'd3 : fmt;
        ca  <= cls(ea_f, ma_f);
        cb  <= (op >= OP_SQRT) ? C_ZERO : cls(eb_f, mb_f);   // SQRT and above use a alone
        sa  <= a[79];
        sb  <= b[79] ^ (op == OP_SUB);           // subtract = add the negation
        xa  <= (ea_f == 15'd0) ? 18'sd1 - $signed({ 11'd0, nm_z }) : $signed({ 3'd0, ea_f });
        xb  <= (eb_f == 15'd0) ? (mb_f == 64'd0 ? -18'sd63 : 18'sd1) : $signed({ 3'd0, eb_f });  // (1 - 64 for 0; others: S_NORMB)
        na  <= nm_v;
        nb  <= mb_f;
        // denormal operand (FST to memory does not report it)
        dnorm <= (op != OP_ROUND && op != OP_RNDINT_ND && ((ea_f == 15'd0 && ma_f != 64'd0) || den[0])) ||
                 (op < OP_SQRT && ((eb_f == 15'd0 && mb_f != 64'd0) || den[1]));   // (SCALE: a only)
        exc <= 6'd0; c1 <= 1'b0; wr <= 1'b1; rq <= 1'b0;
        // (b only for the ops that use it: SQRT / ROUND / RNDINT / SCALE leave b stale - unset after a reset, so the
        // state must not depend on it)
        state <= ((op < OP_SQRT || op >= OP_PREM) && mb_f != 64'd0 && !mb_f[63]) ? S_NORMB : S_SPECIAL;
        // (#53) both operands normal and finite (not from a denormal single / double either): S_SPECIAL would
        // take the arithmetic path with nothing else to do - go there now (na / xa are the fields as they are)
        if (fast_ab) begin
            if (op == OP_MUL) begin
                mul_a <= ma_f; mul_b <= mb_f; it <= 7'd0;
                state <= S_MUL;
            end else begin
                if (fast_swap) begin            // the larger magnitude first (as S_SPECIAL)
                    sa <= b[79] ^ (op == OP_SUB); sb <= a[79];
                    xa <= $signed({ 3'd0, eb_f }); xb <= $signed({ 3'd0, ea_f });
                    na <= mb_f; nb <= ma_f;
                end
                state <= S_ADD;
            end
        end
    end

    S_NORMB: begin                              // b's significand normalized (as a's in S_IDLE)
        xb    <= (br[78:64] == 15'd0) ? 18'sd1 - $signed({ 11'd0, nm_z }) : $signed({ 3'd0, br[78:64] });
        nb    <= nm_v;
        state <= S_SPECIAL;
    end

    // ---------------------------------------------------------------- special operands
    S_SPECIAL: begin
        state <= S_OUT;                         // unless an arithmetic path is taken
        if (ca == C_BAD || cb == C_BAD) begin
            exc[0] <= 1'b1; rput(K_IND, 1'b0); wr <= im;
        end else if (ca == C_SNAN || ca == C_QNAN || cb == C_SNAN || cb == C_QNAN) begin
            // NaN result: a signalling NaN is invalid; the result is the (quieted) NaN,
            // the one with the larger significand when both are NaNs
            exc[0] <= (ca == C_SNAN || cb == C_SNAN);
            wr     <= im || !(ca == C_SNAN || cb == C_SNAN);
            if ((ca == C_SNAN || ca == C_QNAN) && (cb == C_SNAN || cb == C_QNAN))
                // equal significands: the positive one (as the x87 does, whatever the order)
                rput((ar[62:0] > br[62:0] || (ar[62:0] == br[62:0] && !ar[79])) ? K_NA : K_NB, 1'b0);
            else if (ca == C_SNAN || ca == C_QNAN) rput(K_NA, 1'b0);
            else                                   rput(K_NB, 1'b0);
        end else if (
            (opr <= OP_SUB && ca == C_INF && cb == C_INF && sa != sb) ||
            (opr == OP_MUL && ((ca == C_INF && cb == C_ZERO) || (ca == C_ZERO && cb == C_INF))) ||
            (opr == OP_DIV && ((ca == C_INF && cb == C_INF) || (ca == C_ZERO && cb == C_ZERO))) ||
            (opr == OP_SQRT && sa && ca != C_ZERO)) begin
            exc[0] <= 1'b1; rput(K_IND, 1'b0); wr <= im;
        end else if (opr == OP_DIV && cb == C_ZERO && ca == C_FIN) begin
            // finite / 0: zero-divide only (checked before the denormal operand: a
            // denormal dividend does not raise DE here)
            exc[2] <= 1'b1; wr <= zm;
            rput(K_INF, sa ^ sb);
        end else if (dnorm && !dm) begin
            exc[1] <= 1'b1; wr <= 1'b0;         // unmasked denormal: nothing is done
        end else begin
            exc[1] <= dnorm;
            case (opr)
            OP_ADD, OP_SUB:
                if (ca == C_INF)      rput(K_INF, sa);
                else if (cb == C_INF) rput(K_INF, sb);
                else if (ca == C_ZERO && cb == C_ZERO)
                    rput(K_ZERO, (sa == sb) ? sa : (rc == 2'b01));
                else begin
                    // the larger magnitude first
                    if (ca == C_ZERO || (cb != C_ZERO && (xb > xa || (xb == xa && nb > na)))) begin
                        sa <= sb; sb <= sa; xa <= xb; xb <= xa; na <= nb; nb <= na;
                        ca <= cb; cb <= ca;
                    end
                    state <= S_ADD;
                end
            OP_MUL:
                if (ca == C_INF || cb == C_INF) rput(K_INF, sa ^ sb);
                else if (ca == C_ZERO || cb == C_ZERO) rput(K_ZERO, sa ^ sb);
                else begin
                    mul_a <= na; mul_b <= nb; it <= 7'd0;
                    state <= S_MUL;
                end
            OP_DIV:
                if (ca == C_INF)       rput(K_INF, sa ^ sb);
                else if (cb == C_INF)  rput(K_ZERO, sa ^ sb);
                else if (cb == C_ZERO) begin
                    exc[2] <= 1'b1; wr <= zm;
                    rput(K_INF, sa ^ sb);
                end
                else if (ca == C_ZERO) rput(K_ZERO, sa ^ sb);
                else begin
                    rem <= { 6'd0, na }; it <= 7'd0; q <= 68'd0;
                    state <= S_DIV;
                end
            OP_ROUND:
                if (ca == C_INF || ca == C_ZERO) rput(K_AR, 1'b0);
                else begin
                    rs <= sa; rex(xa, 20'sd0, 20'sd0); rm <= { na, 3'b000 };
                    state <= S_RND;
                end
            OP_SCALE:
                if (ca == C_INF || ca == C_ZERO) rput(K_AR, 1'b0);
                else begin
                    rs <= sa; rex(xa, scr, 20'sd0); rm <= { na, 3'b000 };
                    state <= S_RND;
                end
            OP_RNDINT, OP_RNDINT_ND:
                if (ca == C_INF || ca == C_ZERO || xa >= 18'sd16383 + 18'sd63) rput(K_AR, 1'b0);
                else if (xa < 18'sd16383) begin
                    // |a| < 1: 0 or 1 with the sign of a, always inexact
                    exc[5] <= 1'b1;
                    if ((rc == 2'b00 && xa == 18'sd16382 && na != 64'h8000_0000_0000_0000) ||
                        (rc == 2'b01 && sa) || (rc == 2'b10 && !sa)) begin
                        rput(K_ONE, sa);
                        c1 <= 1'b1;
                    end else
                        rput(K_ZERO, sa);
                end else begin
                    rs <= sa; rex(xa, 20'sd0, 20'sd0); rm <= { na, 3'b000 };
                    state <= S_RND;
                end
            OP_PREM, OP_PREM1:
                if (scr[8]) begin
                    // half mode (PREM1, b's exponent one above a's): Q = 1 when |a| > |b| / 2,
                    // the result b - a of the other sign (as S_ADD subtracts); else Q = 0, r = a
                    q <= 68'd0; qrnd <= na > nb;
                    if (na > nb) begin
                        sa <= !sa; sb <= sa; xa <= xb; xb <= xa; na <= nb; nb <= na; cb <= C_FIN;
                        state <= S_ADD;
                    end else rput(K_AR, 1'b0);
                end else begin
                    // the restoring divider (S_DIV) for n + 1 quotient bits
                    rem <= { 6'd0, na }; q <= 68'd0; it <= 7'd67 - scr[6:0];
                    state <= S_DIV;
                end
            default: // SQRT
                if (ca == C_INF || ca == C_ZERO) rput(K_AR, 1'b0);
                else begin
                    // a = (na / 2^63) * 2^u, u = xa - 16383; with u even the radicand is
                    // na / 2^63 in [1, 2), with u odd 2 * na / 2^63 in [2, 4) (the exponent
                    // then halves (u - 1)). 16383 is odd, so u is even when xa is odd.
                    rad <= xa[0] ? { 1'b0, na, 69'd0 } : { na, 70'd0 };
                    rem <= 70'd0; q <= 68'd0; it <= 7'd0;
                    state <= S_SQRT;
                end
            endcase
        end
    end

    // ---------------------------------------------------------------- add / subtract
    S_ADD: begin : add_blk
        reg [17:0] d;
        reg [66:0] xb_al;
        reg [66:0] xbx;
        d = xa - xb;
        xbx = { nb, 3'b000 };
        if (cb == C_ZERO)        xb_al = 67'd0;
        else if (d >= 18'd67)    xb_al = 67'd1;
        else                     xb_al = (xbx >> d) | { 66'd0, |(xbx & ~({67{1'b1}} << d)) };
        eff_sub <= sa != sb;
        sum   <= (sa != sb) ? { 1'b0, na, 3'b000 } - { 1'b0, xb_al } : { 1'b0, na, 3'b000 } + { 1'b0, xb_al };
        sum_e <= xa;
        state <= S_ADDN;
    end
    S_ADDN: begin : addn_blk
        reg [6:0] z;
        z = 7'd67;
        for (k = 0; k < 67; k = k + 1) if (sum[k]) z = 7'd66 - k[6:0];
        rs <= sa;
        if (sum == 68'd0) begin                 // exact cancellation (PREM: a zero remainder, a's sign)
            rput(K_ZERO, (opr == OP_PREM || opr == OP_PREM1) ? sa : (rc == 2'b01));
            state <= S_OUT;
        end else if (sum[67]) begin
            rm <= sum[67:1] | { 66'd0, sum[0] };
            rex(sum_e, 20'sd0, 20'sd1);
            rq <= !(sum_e + 20'sd1 < emin_c);
            state <= (sum_e + 20'sd1 < emin_c) ? S_RND : S_RND2;
        end else begin
            rm <= sum[66:0] << z;
            rex(sum_e, -$signed({ 13'd0, z }), 20'sd0);
            rq <= !(sum_e - $signed({ 13'd0, z }) < emin_c);
            state <= (sum_e - $signed({ 13'd0, z }) < emin_c) ? S_RND : S_RND2;
        end
    end

    // ---------------------------------------------------------------- multiply
    S_MUL: begin
        it <= it + 7'd1;
        if (it == 7'd3) begin                   // (mul_a from S_SPECIAL / S_IDLE -> p1 -> p2 -> p3: valid now)
            rs <= sa ^ sb;
            if (p3[127]) begin
                rm <= { p3[127:62], |p3[61:0] };
                rex(xa, xb, -20'sd16382);
                rq <= !(xa + xb - 20'sd16383 + 20'sd1 < emin_c);
                state <= (xa + xb - 20'sd16383 + 20'sd1 < emin_c) ? S_RND : S_RND2;
            end else begin
                rm <= { p3[126:61], |p3[60:0] };
                rex(xa, xb, -20'sd16383);
                rq <= !(xa + xb - 20'sd16383 < emin_c);
                state <= (xa + xb - 20'sd16383 < emin_c) ? S_RND : S_RND2;
            end
        end
    end

    // ---------------------------------------------------------------- divide (restoring, 1 bit per cycle)
    S_DIV: begin
        if (rem[64:0] >= { 1'b0, nb }) begin
            rem <= { rem[68:0] - { 5'd0, nb }, 1'b0 } ;
            q   <= { q[66:0], 1'b1 };
        end else begin
            rem <= { rem[68:0], 1'b0 };
            q   <= { q[66:0], 1'b0 };
        end
        it <= it + 7'd1;
        if (it == 7'd67) state <= S_ITER_END;
    end

    // ---------------------------------------------------------------- square root (restoring, 1 bit per cycle)
    S_SQRT: begin : sqrt_blk
        reg [69:0] r2, t;
        r2 = { rem[67:0], rad[133:132] };
        t  = { q[67:0], 2'b01 };
        if (r2 >= t) begin
            rem <= r2 - t;
            q   <= { q[66:0], 1'b1 };
        end else begin
            rem <= r2;
            q   <= { q[66:0], 1'b0 };
        end
        rad <= { rad[131:0], 2'b00 };
        it  <= it + 7'd1;
        if (it == 7'd67) state <= S_ITER_END;
    end

    S_ITER_END: begin : iter_end_blk
        reg rnd;
        // PREM: rem = twice the remainder r (S_DIV shifted once more); PREM1 rounds Q up when
        // r > b / 2, or r = b / 2 with Q odd: then the result is b - r, of the other sign.
        // S_ADD / S_ADDN normalize it (as a + 0, or b - r), S_RND packs it (exact; denormal
        // when tiny, UE being masked).
        rnd = (opr == OP_PREM1) && (rem[64:0] >= { 1'b0, nb }) && (rem[64:0] != { 1'b0, nb } || q[0]);
        qrnd <= rnd;
        if (opr == OP_PREM || opr == OP_PREM1) begin
            xa <= scr[7] ? xa - $signed({ 11'd0, scr[6:0] }) : xb;
            xb <= scr[7] ? xa - $signed({ 11'd0, scr[6:0] }) : xb;
            if (rnd) begin
                na <= nb; nb <= rem[64:1]; cb <= C_FIN; sa <= !sa; sb <= sa;
            end else begin
                na <= rem[64:1]; cb <= C_ZERO;
            end
            state <= S_ADD;
        end else if (opr == OP_DIV) begin
            // q = na / nb in (1/2, 2): 68 bits, q[67] is the integer bit
            rs <= sa ^ sb;
            if (q[67]) begin
                rm <= { q[67:2], |q[1:0] | (rem != 70'd0) };
                rex(xa, -xb, 20'sd16383);
            end else begin
                rm <= { q[66:1], q[0] | (rem != 70'd0) };
                rex(xa, -xb, 20'sd16382);
            end
        end else begin
            // q = sqrt(radicand) in [1, 2): q[67] is the integer bit
            rs <= 1'b0;
            rm <= { q[67:2], |q[1:0] | (rem != 70'd0) };
            // exponent: (xa - 16383) / 2 rounded down, + 16383
            re <= ((xa - 20'sd16383) >>> 1) + 20'sd16383;
        end
        if (opr != OP_PREM && opr != OP_PREM1) state <= S_RND;
    end

    // ---------------------------------------------------------------- round and pack
    S_RND: state <= S_RND2;                     // the rounding logic settles on rs/re/rm
    S_RND2: begin : rnd2_blk
        reg wkeep;                              // the result is written (S_OUT's test, a cycle early)
        wkeep = wr;
        c1 <= inc;
        exc[5] <= inexact;
        if (ovf) begin
            exc[3] <= 1'b1;
            if (owrap && !om) begin
                exc[5] <= 1'b1;
                c1     <= 1'b1;
                rput(K_INF, rs);
            end else if (om) begin
                exc[5] <= 1'b1;
                c1     <= ovf_inf;
                rput(ovf_inf ? K_INF : K_MAX, rs);
            end else begin
                rput(K_OVF, rs);
                // memory destination: not written, and only OE is reported
                if (fmtr == 2'd1 || fmtr == 2'd2) begin wr <= 1'b0; wkeep = 1'b0; exc[5] <= 1'b0; c1 <= 1'b0; end
            end
        end else if (uwrap_e) begin
            exc[4] <= 1'b1; exc[5] <= 1'b1; c1 <= 1'b0;
            rput(K_ZERO, rs);
        end else if (tiny_e && !um) begin
            exc[4] <= 1'b1;
            rput(K_UNF, rs);
            if (fmtr == 2'd1 || fmtr == 2'd2) begin wr <= 1'b0; wkeep = 1'b0; exc[5] <= 1'b0; c1 <= 1'b0; end
        end else begin
            exc[4] <= tiny_e && inexact;
            rput(K_RND, rs);
        end
        if ((fmtr == 2'd1 || fmtr == 2'd2) && wkeep) state <= S_PACK;
        else begin done <= 1'b1; state <= S_IDLE; end
    end

    S_OUT: begin
        if ((fmtr == 2'd1 || fmtr == 2'd2) && wr) state <= S_PACK;
        else begin
            done  <= 1'b1;
            state <= S_IDLE;
        end
    end

    // memory formats: r (extended layout; exponent field 0 = a denormal of the target
    // format, already shifted) becomes the single / double encoding
    S_PACK: begin
        rput((fmtr == 2'd1) ? K_P32 : K_P64, 1'b0);
        done  <= 1'b1;
        state <= S_IDLE;
    end
    default: state <= S_IDLE;
    endcase
    if (re_we) re <= re_p + re_q + re_k;
    if (r_we) begin : r_apply
        reg [14:0] e;
        reg signed [19:0] te;
        e = r[78:64];
        case (r_k)
        K_IND:  r <= INDEFINITE;
        K_NA:   r <= { ar[79:63], 1'b1, ar[61:0] };
        K_NB:   r <= { br[79:63], 1'b1, br[61:0] };
        K_INF:  r <= { r_sg, 15'h7FFF, 64'h8000_0000_0000_0000 };
        K_ZERO: r <= { r_sg, 79'd0 };
        K_ONE:  r <= { r_sg, 15'h3FFF, 64'h8000_0000_0000_0000 };
        K_AR:   r <= ar;
        K_MAX:  r <= { rs, emax[14:0], rmant_ones };
        K_OVF:  r <= { rs, exp_ovf_adj[14:0], rmant[66:3] };
        K_UNF:  r <= { rs, exp_unf_adj[14:0], rmant[66:3] };
        K_RND:  r <= { rs, rexp[14:0], rmant[66:3] };
        K_P32:  begin
                    te = $signed({ 5'd0, e }) - 20'sd16383 + 20'sd127;
                    r <= { 48'd0, r[79], (e == 15'h7FFF) ? 8'hFF : (e == 15'd0) ? 8'h00 : te[7:0], r[62:40] };
                end
        default: begin                  // K_P64
                    te = $signed({ 5'd0, e }) - 20'sd16383 + 20'sd1023;
                    r <= { 16'd0, r[79], (e == 15'h7FFF) ? 11'h7FF : (e == 15'd0) ? 11'h000 : te[10:0], r[62:11] };
                end
        endcase
    end
end

endmodule
