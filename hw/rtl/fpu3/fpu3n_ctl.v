// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// fpu3n_ctl: FPU3N's control half (docs/CORE3_FPU.md, "FPU3N control: as built"). fpu.v's programmer's model run by
// microcode (tools/fpu3n_ucode.py -> fpu3n_urom.v / fpu3n_uop.vh) over the execution unit fpu3n_ex.
//
//   ACC  the CPU interface: start, operand pieces (pb, the FRSTOR image), latched until dispatch
//   S    the micro-op from the ROM (block RAM, registered): sequencing, stack checks and renaming (top, empty,
//        rmap), condition codes / flags set by the microcode, the execution tag, scoreboard (pend) stalls
//   RD   register file / constant / memory-operand reads -> XA / XB
//   IS   to fpu3n_ex (in_*), or a move (MOV: the register file's write port), or an IS function (XAM, the
//        environment, FBSTP's BCD, ...)
//   W    fpu3n_ex's result, registered: the register file / store buffer, flags, C1 / CC by ownership
// Results come back out of order; a register being written is pending (pend) and stalls a micro-op reading or
// writing it in S. With an exception unmasked (serial mode) each user-visible operation completes before the next
// micro-op, and its pops wait for its result (fpu.v: nothing popped when an unmasked exception suppressed the write).
`ifdef C3_JITTER
`include "c3_jit.vh"
`endif
module fpu3n_ctl #(
    parameter TW = 4,
    parameter W_REG = 0                         // 1: fpu3n_ex's outputs registered before W (one cycle more a result)
) (
    input               clk,
    input               rst_n,

    input               start,
    input               abort,
    input       [10:0]  opcode,
    input               op16,
    input               pm,
    input       [31:0]  ip,
    input       [15:0]  cs,
    input       [31:0]  dp,
    input       [15:0]  ds,

    input       [31:0]  din,
    input               din_valid,
    output      [31:0]  dout,
    output              out_valid,
    output              out_word,
    output reg          out_skip,
    input               dout_ack,

    output              busy,
    output              busy_run,
    output              idle,
    output reg          ax_we,
    output reg  [15:0]  ax,
    output              ferr,
    output      [15:0]  status,
    output      [15:0]  control,
    output              unimpl,

    // fpu3n_ex
    output              ex_kill,
    output              ex_in_v,
    output      [4:0]   ex_in_op,
    output      [79:0]  ex_in_a,
    output      [79:0]  ex_in_b,
    output      [11:0]  ex_in_cw,
    output      [1:0]   ex_in_fmt,
    output      [1:0]   ex_in_den,
    output signed [17:0] ex_in_scale,
    output    [TW-1:0]  ex_in_tag,
    input               ex_rdy_add,
    input               ex_rdy_mul,
    input               ex_rdy_it,
    input               ex_idle,
    input               ex_out_v,
    input     [TW-1:0]  ex_out_tag,
    input       [79:0]  ex_out_r,
    input               ex_out_wr,
    input       [5:0]   ex_out_exc,
    input               ex_out_c1,
    input       [2:0]   ex_out_cc,
    input               ex_out_ccw,
    input       [63:0]  ex_out_q,
    input               ex_out_qrnd,
    input               ex_pre_v,               // fpu3n_ex: the result of tag ex_pre_tag comes on ex_out_v two cycles later
    input     [TW-1:0]  ex_pre_tag
);

`include "fpu3n_uop.vh"
// (C3_JITTER, simulation only: c3_jit.vh) S stalls (hz_jit: S's word waits - a_pass waits with it, as it must) and the
// execution unit's ready drops, at random
`ifdef C3_JITTER
wire        j_s, j_ex;
c3_jit #(.ID(8)) jit_s (.clk(clk), .j(j_s));
c3_jit #(.ID(9)) jit_ex (.clk(clk), .j(j_ex));
`else
wire        j_s = 1'b0, j_ex = 1'b0;
`endif

localparam [79:0] INDEF = { 1'b1, 15'h7FFF, 64'hC000_0000_0000_0000 };
localparam NT = 1 << TW;

assign unimpl = 1'b0;
assign ex_kill = 1'b0;

// ================================================================ programmer's state
reg  [15:0] cw;
reg  [5:0]  flags;
reg         sf, c0, c1, c2, c3;
reg  [2:0]  top;
reg  [7:0]  empty;                              // by absolute register
reg  [2:0]  rmap [0:7];                         // absolute register -> register file slot
reg  [31:0] fip, fdp;
reg  [15:0] fcs, fds;
reg  [10:0] fop;
wire        es = |(flags & ~cw[5:0]);
wire [15:0] sw = { es, c3, top, c2, c1, c0, es, sf, flags };
assign ferr = es;
assign status = sw;
assign control = cw;
// (sys100 F3) the instruction / data pointers are written in the cycle after the dispatch, from copies of the ACC
// registers loaded every cycle: disp (S's hazards, ~12 levels) was the enable of these 107 flip-flops (-0.37 at 100 MHz).
// Readers: the environment stores (IS, two or more cycles after their dispatch) and k_* at the next dispatch (fx_v there)
reg         fx_v, fx_m;
reg  [31:0] x_ip, x_dp;
reg  [15:0] x_cs, x_ds;
reg  [10:0] x_op;
// state at a store's start (restored on abort)
reg  [15:0] k_cw;
reg  [5:0]  k_flags;
reg         k_sf;
reg  [3:0]  k_c;
reg  [2:0]  k_top;
reg  [7:0]  k_empty;
reg  [31:0] k_fip, k_fdp;
reg  [15:0] k_fcs, k_fds;
reg  [10:0] k_fop;

// ================================================================ ACC: the CPU interface
wire [4:0]  dec_n;
wire [26:0] dec_wm;
wire        dec_load, dec_store, dec_ctrl, dec_ax;
fpu_decode dec (.opcode(opcode), .op16(op16), .n(dec_n), .word_mask(dec_wm), .load(dec_load),
                .store(dec_store), .ctrl(dec_ctrl), .ax(dec_ax));
reg         a_v;
reg  [10:0] a_op;
reg         a_op16, a_pm, a_load, a_ctrl;
reg  [31:0] a_ip, a_dp;
reg  [15:0] a_cs, a_ds;
reg  [4:0]  a_n, a_nin;
reg  [26:0] a_wm;
reg  [31:0] pb [0:6];
reg         acc_hold;                           // FLDENV / FRSTOR: pieces read by the microcode
reg         sbusy;                              // a store / FNSTSW AX until its output is decided
wire        a_ready = a_v && (!a_load || a_nin == a_n);
wire [5:0]  ih  = { a_nin, 1'b0 } - 6'd14, ih1 = ih + 6'd1;   // the image halfwords of the piece on din (>= 7)
// its memory operand's type: 1 m32 real, 2 m64 real, 3 m16 int, 4 m32 int, 5 m64 int, 0 raw
wire [2:0]  a_esc = a_op[10:8], a_reg = a_op[5:3];
wire        a_mem = a_op[7:6] != 2'b11;
wire [2:0]  a_mt = !a_mem ? 3'd0 :
                   (a_esc == 3'd0 || (a_esc == 3'd1 && a_reg == 3'd0)) ? 3'd1 :
                   (a_esc == 3'd4 || (a_esc == 3'd5 && a_reg == 3'd0)) ? 3'd2 :
                   (a_esc == 3'd6 || (a_esc == 3'd7 && a_reg == 3'd0)) ? 3'd3 :
                   (a_esc == 3'd2 || (a_esc == 3'd3 && a_reg == 3'd0)) ? 3'd4 :
                   (a_esc == 3'd7 && a_reg == 3'd5) ? 3'd5 : 3'd0;
// (with an exception unmasked, until the instruction is done: the CPU sees ES / FERR before it starts the next)
wire        ser_busy;
reg         cbusy;                              // a control instruction (FLDCW unmasking, ...) until it is done
// (a_pass: ACC takes the next start in the cycle the IDLE word dispatches this one - not for a control instruction,
//  FLDENV / FRSTOR (their pieces stay in pb) or in serial mode; a_pass is shallow: the IDLE word's own s_go)
wire        a_pass;
assign busy = (a_v && !a_pass) || sbusy || acc_hold || ser_busy || cbusy;
assign busy_run = busy;

// the FNSAVE / FRSTOR register image: 40 halfwords, 5 RAMs (halfword h: RAM h % 5, row h / 5)
reg  [2:0]  img_wa [0:4];
reg  [15:0] img_wd [0:4];
reg  [4:0]  img_we;
reg  [2:0]  img_ra [0:4];
wire [15:0] img_q [0:4];
genvar gi;
generate for (gi = 0; gi < 5; gi = gi + 1) begin : g_img
    (* ram_style = "distributed" *) reg [15:0] m [0:7];
    always @(posedge clk) if (img_we[gi]) m[img_wa[gi]] <= img_wd[gi];
    assign img_q[gi] = m[img_ra[gi]];
end endgenerate

// ================================================================ the store buffer / output
reg  [31:0] obuf [0:6];
reg         outing;
reg  [4:0]  nout, o_n;
reg  [26:0] o_wm;
assign out_valid = outing && (nout < o_n);
assign out_word  = o_wm[nout];
wire [5:0]  oh = { nout, 1'b0 } - 6'd14;        // the image halfword of piece nout (>= 7)
wire [5:0]  oh1 = oh + 6'd1;
assign dout = (nout < 5'd7) ? obuf[nout[2:0]] : { img_q[oh1 % 5], img_q[oh % 5] };

// ================================================================ the instruction being run (from dispatch)
reg  [10:0] c_op;
reg         c_op16, c_pm, c_md, c_msn;
reg  [4:0]  c_n;
reg  [26:0] c_wm;
reg  [2:0]  mt_q;
wire [79:0] mbs;                                // mb for a word in the clock after the dispatch (raw formats)
reg  [79:0] mb;                                 // its memory operand (pieces 0..2)

// ================================================================ microcode sequencer state
reg  [4:0]  lc;
reg  [7:0]  kp;
reg  [7:0]  uf;                                 // { type[2:0], USX XNEG SWAP LP1 TAN }
reg  [1:0]  uq;
reg         uc_gt, uc_wr, q_rnd;
reg  [63:0] qsave;
reg  signed [17:0] pscale;
reg         p_ltm1, p_eqm1, p_ge64;
reg         ser_wait;
// classes (IS: isf CLS)
reg         ka_zero, ka_den, ka_inf, ka_nan, ka_snb, ka_nb, ka_bad, ka_sign, ka_big63, ka_lthalf, ka_lt1, ka_gt1,
            ka_one, ka_big0, ka_gtp4;
reg         kb_zero, kb_den, kb_inf, kb_nan, kb_bad, kb_sign;
// C1 / CC ownership: the latest claim (an execution tag, or the IS stage) writes, others are dropped
reg         c1_own_v, c1_own_is, cc_own_v, cc_own_is;
reg  [TW-1:0] c1_own_t, cc_own_t;

// ================================================================ S: the micro-op
wire [UW-1:0] uw_b;                         // the ROM's block RAM output
wire [1:0]    uw_k;                         // (90 MHz) asel[1], mk1[2] again, from the ROM's LUT copy (equal)
wire [UW-1:0] uw;
assign uw = { uw_b[UW-1:F_MK1_L+3], uw_k[1], uw_b[F_MK1_L+1:F_ASEL_L+2], uw_k[0], uw_b[F_ASEL_L:0] };
reg         s_v;
reg  [9:0]  s_pc;
wire [2:0]  u_seq  = uw[F_SEQ_L +: F_SEQ_W];
wire [5:0]  u_cond = uw[F_COND_L +: F_COND_W];
wire [9:0]  u_tgt  = uw[F_TGT_L +: F_TGT_W];
wire [5:0]  u_chk  = uw[F_CHK_L +: F_CHK_W];
wire        u_drn  = uw[F_DRN_L];
wire        u_snap = uw[F_SNAP_L];
wire [1:0]  u_act  = uw[F_ACT_L +: F_ACT_W];
wire [4:0]  u_exop = uw[F_EXOP_L +: F_EXOP_W];
wire [1:0]  u_fmt  = uw[F_FMT_L +: F_FMT_W];
wire        u_cwk  = uw[F_CWK_L];
wire [1:0]  u_den  = uw[F_DEN_L +: F_DEN_W];
wire [4:0]  u_asel = uw[F_ASEL_L +: F_ASEL_W];
wire [4:0]  u_bsel = uw[F_BSEL_L +: F_BSEL_W];
wire [4:0]  u_dsel = uw[F_DSEL_L +: F_DSEL_W];
wire        u_rik  = uw[F_RIK_L];
wire [3:0]  u_xf   = uw[F_XF_L +: F_XF_W];
wire        u_sv   = uw[F_SV_L];
wire [3:0]  u_mk1  = uw[F_MK1_L +: F_MK1_W];
wire [1:0]  u_mk2  = uw[F_MK2_L +: F_MK2_W];
wire [1:0]  u_td   = uw[F_TD_L +: F_TD_W];
wire [6:0]  u_setf = uw[F_SETF_L +: F_SETF_W];
wire [2:0]  u_c1op = uw[F_C1OP_L +: F_C1OP_W];
wire [2:0]  u_ccop = uw[F_CCOP_L +: F_CCOP_W];
wire [2:0]  u_ccv  = uw[F_CCV_L +: F_CCV_W];
wire        u_fl   = uw[F_FL_L];
wire [2:0]  u_rnf  = uw[F_RNF_L +: F_RNF_W];
wire [3:0]  u_isf  = uw[F_ISF_L +: F_ISF_W];
wire        u_obgo = uw[F_OBGO_L];
wire        u_skp  = uw[F_SKP_L];
wire [7:0]  u_k    = uw[F_K_L +: F_K_W];
wire [2:0]  u_aux  = uw[F_AUX_L +: F_AUX_W];
wire        u_qs   = uw[F_QS_L];

wire [2:0]  u_i  = u_rik ? u_k[2:0] : c_op[2:0];
wire [2:0]  ab0 = top, ab1 = top + 3'd1, abn = top - 3'd1, abi = top + u_i;
wire [2:0]  sl0 = rmap[ab0], sl1 = rmap[ab1], sln = rmap[abn], sli = rmap[abi];
// a register-file operand: { valid, address }
function [5:0] rfa(input [4:0] s, input [2:0] s0, input [2:0] s1, input [2:0] si, input [2:0] sn);
    begin
        case (s)
        SEL_ST0:  rfa = { 3'b100, s0 };
        SEL_ST1:  rfa = { 3'b100, s1 };
        SEL_STI:  rfa = { 3'b100, si };
        SEL_PUSH: rfa = { 3'b100, sn };
        SEL_MS:   rfa = 6'b110000;
        default:  rfa = (s[4:3] == 2'b01) ? { 3'b101, s[2:0] } : 6'd0;
        endcase
    end
endfunction
wire [5:0]  fa = rfa(u_asel, sl0, sl1, sli, sln);
wire [5:0]  fb = rfa(u_bsel, sl0, sl1, sli, sln);
wire [5:0]  fd = rfa(u_dsel, sl0, sl1, sli, sln);
wire        u_dob = u_dsel == SEL_OB;
wire        u_ex  = u_act == ACT_EX;
wire        u_pipe = (u_act != ACT_NONE) || (u_isf != ISF_NONE);
wire        u_idle = u_seq == SEQ_IDLE;

reg  [1:0]  rd_act;
reg  [4:0]  rd_op, rd_asel, rd_bsel, rd_ra, rd_rb, rd_wa;
reg  [1:0]  rd_fmt, rd_den;
reg         rd_cwk, rd_xc, rd_sv, rd_obgo, rd_dob, rd_drf, rd_e0;
reg  [3:0]  rd_xf, rd_isf;
reg  [TW-1:0] rd_tag;
reg  [2:0]  rd_ri;
reg  [7:0]  rd_k;
// pipeline registers (declared here: S looks at them)
reg         rd_v, is_v;
wire        w_v;
reg  [16:0] pend;
reg  [NT-1:0] tbusy, tdead;
reg         snapped;
reg  [TW-1:0] tg;
reg         bcd_run, bcd_done;
wire        is_go;
wire        rd_free = !rd_v || !is_v || is_go;  // RD can take a micro-op (RD moves on, or is empty)
(* keep = "true" *) wire [7:0] est;            // (below)
wire        eci;
wire        quiet = !rd_v && !is_v && !w_v && (tbusy == {NT{1'b0}});

// conditions
reg         cnd;
always @* begin
    case (u_cond)
    COND_E0:     cnd = est[0];           // (sys100 Y2: by stack position, from registers only)
    COND_E1:     cnd = est[1];
    COND_EI:     cnd = eci;              // (no such word has its own index, u_rik; checked below)
    COND_ENF:    cnd = !est[7];
    COND_IM:     cnd = cw[0];
    COND_DM:     cnd = cw[1];
    COND_ZM:     cnd = cw[2];
    COND_MD:     cnd = c_md;
    COND_MSN:    cnd = c_msn;
    COND_MSIGN:  cnd = mbs[79];          // (FBLD: raw)
    COND_UF_TAN: cnd = uf[UF_TAN];
    COND_UF_LP1: cnd = uf[UF_LP1];
    COND_UF_SWAP: cnd = uf[UF_SWAP];
    COND_UF_XNEG: cnd = uf[UF_XNEG];
    COND_UF_USX: cnd = uf[UF_USX];
    COND_UT_SIN: cnd = uf[7:5] == UT_SIN;
    COND_UT_COS: cnd = uf[7:5] == UT_COS;
    COND_UT_SC:  cnd = uf[7:5] == UT_SC;
    COND_UT_TAN: cnd = uf[7:5] == UT_TAN;
    COND_UT_F2X: cnd = uf[7:5] == UT_F2X;
    COND_UT_YL:  cnd = uf[7:5] == UT_YL;
    COND_UT_AT:  cnd = uf[7:5] == UT_AT;
    COND_UC_GT:  cnd = uc_gt;
    COND_UWR:    cnd = uc_wr;
    COND_QRND:   cnd = q_rnd;
    COND_A_ZERO: cnd = ka_zero;
    COND_A_DEN:  cnd = ka_den;
    COND_A_INF:  cnd = ka_inf;
    COND_A_NAN:  cnd = ka_nan;
    COND_A_SNB:  cnd = ka_snb;
    COND_A_NB:   cnd = ka_nb;
    COND_A_BAD:  cnd = ka_bad;
    COND_A_SIGN: cnd = ka_sign;
    COND_B_ZERO: cnd = kb_zero;
    COND_B_DEN:  cnd = kb_den;
    COND_B_INF:  cnd = kb_inf;
    COND_B_NAN:  cnd = kb_nan;
    COND_B_BAD:  cnd = kb_bad;
    COND_B_SIGN: cnd = kb_sign;
    COND_A_BIG63: cnd = ka_big63;
    COND_A_LTHALF: cnd = ka_lthalf;
    COND_A_LT1:  cnd = ka_lt1;
    COND_A_GT1:  cnd = ka_gt1;
    COND_A_ONE:  cnd = ka_one;
    COND_A_BIG0: cnd = ka_big0;
    COND_A_GTP4: cnd = ka_gtp4;
    COND_ANY_BAD: cnd = ka_bad || kb_bad;
    COND_ANY_NB: cnd = ka_nb || kb_nan || kb_bad;
    COND_ANY_DEN: cnd = ka_den || kb_den;
    COND_SXOR:   cnd = ka_sign ^ kb_sign;
    COND_S1XLT:  cnd = kb_sign ^ ka_lt1;
    COND_P_LTM1: cnd = p_ltm1;
    COND_P_EQM1: cnd = p_eqm1;
    COND_P_GE64: cnd = p_ge64;
    COND_UQ0:    cnd = uq[0];
    COND_UQ1:    cnd = uq[1];
    COND_UQX:    cnd = uq[0] ^ uq[1];
    default:     cnd = 1'b0;
    endcase
end

// (85 MHz timing) S's register hazard and stack check from per-stack-position bits computed from registers only
// (pend / rmap / top / empty / c_op): the ROM word's bits only select among them. Before, the word went through u_i ->
// top + u_i -> rmap -> rfa -> pend[...] (ROM clock-to-out, then ~7 levels to s_go). Same values every cycle:
//   pst[j] = pend[rmap[top + j]] (ST(j)'s pending bit), est[j] = empty[top + j]; ST(-1) (PUSH) = ST(7)
(* keep = "true" *) wire [7:0] pst;
// (sys100 Y3) rms[j] = rmap[top + j]: the map kept in stack order (the two muxes before pend were 1.8 ns of the enables'
// path). A word's push / pops / exchange move it along; after any other change of top it is read again: one clock without
// rms_ok, which holds only the words that read registers.
reg  [2:0]  rms [0:7];
reg         rms_ok, rms_bad;
genvar gj;
generate for (gj = 0; gj < 8; gj = gj + 1) begin : g_pst
    wire [2:0] aj = top + gj[2:0];
    assign pst[gj] = pend[rms[gj]];
    assign est[gj] = empty[aj];
end endgenerate
wire        pci = pst[c_op[2:0]];
assign      eci = est[c_op[2:0]];
wire        p_i = u_rik ? pst[u_k[2:0]] : pci;          // ST(i) of the word (u_i)
// a register-file operand's pending bit (rfa's cases, in its order)
function pf(input [4:0] s, input [7:0] ps, input pi, input [16:0] pd);
    begin
        case (s)
        SEL_ST0:  pf = ps[0];
        SEL_ST1:  pf = ps[1];
        SEL_STI:  pf = pi;
        SEL_PUSH: pf = ps[7];
        SEL_MS:   pf = pd[16];
        default:  pf = (s[4:3] == 2'b01) ? pd[{ 2'b01, s[2:0] }] : 1'b0;
        endcase
    end
endfunction
wire        fault = |(u_chk & { c_msn, c_md, !est[7], eci, est[1], est[0] });
wire        ser = cw[5:0] != 6'h3F;
wire        u_defer = ser && u_ex && u_fl && (u_td == 2'd1 || u_td == 2'd2);
wire        u_outw = u_obgo || u_dob || u_isf == ISF_ENV || u_isf == ISF_ENVM || u_isf == ISF_CWOUT ||
                     u_isf == ISF_SWOUT || u_isf == ISF_IMGW || u_isf == ISF_BCDS;
wire        hz_drn  = (u_drn || ser_wait) && !quiet;
wire        hz_late = u_cond[5] && (rd_v || is_v);
wire        hz_reg  = u_pipe && (!rms_ok || pf(u_asel, pst, p_i, pend) || pf(u_bsel, pst, p_i, pend) ||
                                 (u_act != ACT_NONE && pf(u_dsel, pst, p_i, pend)));
wire        hz_tag  = u_ex && tbusy[tg];
wire        hz_out  = u_outw && outing;
wire        hz_pipe = u_pipe && !rd_free;
// synthesis translate_off
always @(posedge clk) if (rst_n) begin
    if (s_v && u_rik && (u_cond == COND_EI || u_chk[2] || u_rnf == RNF_XCH)) $display("[fpu3n] ERROR %0t a word with its own index tests ST(i)", $time);
    if (s_v && ((u_cond == COND_E0 && cnd !== empty[ab0]) || (u_cond == COND_E1 && cnd !== empty[ab1]) ||
                (u_cond == COND_EI && cnd !== empty[abi]) || (u_cond == COND_ENF && cnd !== !empty[abn]))) $display("[fpu3n] ERROR %0t condition", $time);
    if (rms_ok) for (rmc = 0; rmc < 8; rmc = rmc + 1)
        if (rms[rmc] !== rmap[top + rmc[2:0]]) $display("[fpu3n] ERROR %0t map in stack order %0d: %0d %0d", $time, rmc, rms[rmc], rmap[top + rmc[2:0]]);
end
integer rmc;
// synthesis translate_on
// (dispatch replaces mb: not while RD holds a micro-op that reads it)
wire        rd_um = rd_v && ((rd_asel >= SEL_M32R && rd_asel <= SEL_MI64) || (rd_bsel >= SEL_M32R && rd_bsel <= SEL_MI64));
wire        hz_idle = u_idle && (!a_ready || rd_um);
wire        s_go = s_v && !abort && !hz_drn && !hz_late && !hz_reg && !hz_tag && !hz_out && !hz_pipe && !hz_idle && !j_s;
wire        eff = s_go && !u_idle && !fault;   // the micro-op's effects
wire        env_go = s_v && !abort && !hz_drn && !hz_late && !hz_tag && !hz_out && !hz_pipe && !hz_idle && !j_s && !u_idle;
reg         disp_q;
reg  [31:0] pb0_q;                              // pb[0] as of the clock before: a new instruction may start, with its first
always @(posedge clk) pb0_q <= pb[0];           // piece, in the dispatch's own clock
assign      mbs = disp_q ? { pb[2][15:0], pb[1], pb0_q } : mb;
initial disp_q = 1'b0;
// synthesis translate_off
always @(posedge clk) if (rst_n && s_v && (u_rnf == RNF_FINIT || u_rnf == RNF_FLDENV) && env_go !== eff)
    $display("[fpu3n] ERROR %0t env_go %b eff %b", $time, env_go, eff);
reg  [79:0] mbx;                               // mb as it was, loaded at the dispatch
always @(posedge clk) begin
    if (disp) case (a_mt)
        3'd1:    mbx <= cv32(pb[0]);
        3'd2:    mbx <= cv64({ pb[1], pb[0] });
        3'd3:    mbx <= { 16'h403E, { 48{ pb[0][15] } }, pb[0][15:0] };
        3'd4:    mbx <= { 16'h403E, { 32{ pb[0][31] } }, pb[0] };
        3'd5:    mbx <= { 16'h403E, pb[1], pb[0] };
        default: mbx <= { pb[2][15:0], pb[1], pb[0] };
    endcase
    if (rst_n && !disp_q && mb !== mbx) $display("[fpu3n] ERROR %0t memory operand %h %h", $time, mb, mbx);
    if (rst_n && rd_um && rd_v && disp_q) $display("[fpu3n] ERROR %0t memory operand read too early", $time);
    if (rst_n && disp_q && s_v && ((u_rnf == RNF_FLDCW && mbs[15:0] !== mbx[15:0]) || (u_cond == COND_MSIGN && mbs[79] !== mbx[79])))
        $display("[fpu3n] ERROR %0t raw memory operand", $time);
end
reg  [106:0] kx;                               // the pointers as they were kept at the dispatch itself
always @(posedge clk) begin
    if (disp) kx <= { fx_v ? { x_ip, x_cs, x_op } : { fip, fcs, fop }, (fx_v && fx_m) ? { x_dp, x_ds } : { fdp, fds } };
    if (rst_n && abort && !a_v && kx !== (disp_q ? { fip, fcs, fop, fdp, fds } : { k_fip, k_fcs, k_fop, k_fdp, k_fds }) && kx !== 107'd0)
        $display("[fpu3n] ERROR %0t kept pointers %h", $time, kx);
end
// synthesis translate_on
// an END word dispatches the next instruction itself (no IDLE word between) when it is there, the word does not read
// mb at RD (dispatch replaces it), and not in serial mode (there the IDLE word waits for ser_wait)
wire        u_um = u_pipe && ((u_asel >= SEL_M32R && u_asel <= SEL_MI64) || (u_bsel >= SEL_M32R && u_bsel <= SEL_MI64));
wire        end_ok = a_ready && !rd_um && !u_um && !ser;
wire        disp = s_go && (u_idle || (u_seq == SEQ_END && !fault && end_ok));
wire        a_hop = a_op[7:6] != 2'b11 && (a_op[10:8] == 3'd1 || a_op[10:8] == 3'd5) && a_op[5:3] == 3'd4;
assign      a_pass = s_v && u_idle && !abort && a_ready && !rd_um && !ser_wait && !ser && !a_ctrl && !a_hop && !j_s;

// next micro-op address
wire [7:0]  ent = fpu3n_entry(a_op);
reg  [9:0]  nxt;
always @* begin
    case (u_seq)
    SEQ_END:  nxt = end_ok ? { 2'b00, ent } : IDLE_ADDR;
    SEQ_JMP:  nxt = u_tgt;
    SEQ_BR:   nxt = cnd ? u_tgt : s_pc + 10'd1;
    SEQ_BRN:  nxt = cnd ? s_pc + 10'd1 : u_tgt;
    SEQ_IDLE: nxt = { 2'b00, ent };
    SEQ_LOOP: nxt = (lc != 5'd0) ? u_tgt : s_pc + 10'd1;
    default:  nxt = s_pc + 10'd1;
    endcase
    if (fault && !u_idle) nxt = u_tgt;
end
wire [9:0]  ua = s_v ? nxt : IDLE_ADDR;
wire        uen = !s_v || s_go;
fpu3n_urom urom (.clk(clk), .en(uen), .addr(ua), .q(uw_b), .qk(uw_k));
// synthesis translate_off
always @(posedge clk) if (uw_k !== { uw_b[F_MK1_L+2], uw_b[F_ASEL_L+1] })
    $display("[fpu3n] ERROR %0t micro-op ROM LUT copy %b != block RAM %b", $time, uw_k, { uw_b[F_MK1_L+2], uw_b[F_ASEL_L+1] });
// synthesis translate_on

// synthesis translate_off
reg  [159:0] kx_old;                            // as it was: read when S sends a word
wire [159:0] kx_new = { krom.rom[u_k], krom.rom[kab] };
always @(posedge clk) begin
    if (s_go && u_pipe) kx_old <= kx_new;
    if (rst_n && rd_v && { kqa, kqb } !== kx_old) $display("[fpu3n] ERROR %0t constants", $time);
end
// synthesis translate_on
// constants: port A k (KON), port B k + 1 / kp / a BCD digit
wire        u_kb = u_asel == SEL_KDIG || u_bsel == SEL_KDIG || u_bsel == SEL_KON1 || u_bsel == SEL_KP;
wire [3:0]  dig = mbs[{ lc, 2'b00 } +: 4];
wire [7:0]  kab = (u_asel == SEL_KDIG || u_bsel == SEL_KDIG) ? KDIG_BASE + { 4'd0, dig } :
                  (u_bsel == SEL_KP) ? kp : u_k + 8'd1;
wire [79:0] kqa, kqb;
// (sys100 V1) read whenever RD can take a micro-op, not only when S sends one (the hazards were four block RAMs' enable, -0.35
// at 100 MHz): then RD is empty the clock after, and nobody looks at the constants
wire        k_en = rd_free;
fpu3n_krom krom (.clk(clk), .ena(k_en), .enb(k_en), .aa(u_k), .ab(kab), .qa(kqa), .qb(kqb));

// ================================================================ the execution table (by tag)
// { dpn[1:0], obgo, fmt[1:0], fist, cmp, qs, ccx[1:0], c1q, fl, dob, drf, wa[4:0] }
localparam TBW = 20;
reg  [TBW-1:0] tab [0:NT-1];
localparam [1:0] CCX_NONE = 2'd0, CCX_EX = 2'd1, CCX_Q = 2'd2, CCX_UC = 2'd3;
wire [1:0]  u_ccx = (u_ccop == CC_EX) ? CCX_EX : (u_ccop == CC_Q) ? CCX_Q : (u_ccop == CC_UC) ? CCX_UC : CCX_NONE;
wire [TBW-1:0] u_tab = { u_defer ? u_td : 2'd0, u_obgo, u_fmt, u_exop == EX_FIST,
                         u_exop == EX_CMP || u_exop == EX_UCMP, u_qs, u_ccx, u_c1op == C1_Q, u_fl, u_dob, fd[5], fd[4:0] };

// ================================================================ RD
wire [79:0] rf_qa, rf_qb;
reg         rf_we;
reg  [4:0]  rf_wa;
reg  [79:0] rf_wd;
wire [15:0] rf_tags;
// (fpu3n_rf rf: after the write select, below)
always @* begin : img_rd
    integer j;
    for (j = 0; j < 5; j = j + 1)
        img_ra[j] = (rd_v && (rd_asel == SEL_IMG)) ? rd_ri :
                    (j == oh % 5) ? oh / 5 : oh1 / 5;
end
wire [79:0] img_row = { img_q[4], img_q[3], img_q[2], img_q[1], img_q[0] };

function [79:0] cv32(input [31:0] m);
    begin
        if (m[30:23] == 8'd0)
            cv32 = (m[22:0] == 23'd0) ? { m[31], 79'd0 } : { m[31], 15'd16257, 1'b0, m[22:0], 40'd0 };
        else if (m[30:23] == 8'hFF) cv32 = { m[31], 15'h7FFF, 1'b1, m[22:0], 40'd0 };
        else cv32 = { m[31], { 7'd0, m[30:23] } + 15'd16256, 1'b1, m[22:0], 40'd0 };
    end
endfunction
function [79:0] cv64(input [63:0] m);
    begin
        if (m[62:52] == 11'd0)
            cv64 = (m[51:0] == 52'd0) ? { m[63], 79'd0 } : { m[63], 15'd15361, 1'b0, m[51:0], 11'd0 };
        else if (m[62:52] == 11'h7FF) cv64 = { m[63], 15'h7FFF, 1'b1, m[51:0], 11'd0 };
        else cv64 = { m[63], { 4'd0, m[62:52] } + 15'd15360, 1'b1, m[51:0], 11'd0 };
    end
endfunction
// the operand sources: A and B (memory forms come converted in mb; B never needs the image or the quotient)
function [79:0] src_a(input [4:0] s, input [79:0] rq);
    begin
        case (s)
        SEL_M32R, SEL_M64R, SEL_M80, SEL_MI16, SEL_MI32, SEL_MI64: src_a = mb;
        SEL_KON:  src_a = kqa;
        SEL_KON1, SEL_KP, SEL_KDIG: src_a = kqb;
        SEL_IMG:  src_a = img_row;
        SEL_MQ:   src_a = { uf[UF_USX], 15'h403E, qsave };
        default:  src_a = rq;
        endcase
    end
endfunction
function [79:0] src_b(input [4:0] s, input [79:0] rq);
    begin
        case (s)
        SEL_M32R, SEL_M64R, SEL_M80, SEL_MI16, SEL_MI32, SEL_MI64: src_b = mb;
        SEL_KON:  src_b = kqa;
        SEL_KON1, SEL_KP, SEL_KDIG: src_b = kqb;
        default:  src_b = rq;
        endcase
    end
endfunction

// ================================================================ IS
reg  [79:0] xa, xb;
reg  [1:0]  is_act;
reg  [4:0]  is_op, is_wa;
reg  [1:0]  is_fmt, is_den;
reg         is_cwk, is_xc, is_sv, is_obgo, is_dob, is_drf, is_e0;
reg  [3:0]  is_xf, is_isf;
reg  [TW-1:0] is_tag;
reg  [2:0]  is_ri;
reg  [7:0]  is_k;
wire        ex_rdy = ex_rdy_add && ex_rdy_mul && ex_rdy_it && !j_ex;
wire        is_ex = is_act == ACT_EX;
wire        is_mov = is_act == ACT_MOV;
assign is_go = is_v && (is_ex ? ex_rdy : (is_mov && is_drf) ? !w_v : (is_isf == ISF_BCDS) ? bcd_done : 1'b1);
assign ex_in_v = is_v && is_ex && ex_rdy;
assign ex_in_op = is_op;
assign ex_in_a = xa;
assign ex_in_b = xb;
assign ex_in_cw = is_cwk ? 12'h37F : cw[11:0];
assign ex_in_fmt = is_fmt;
assign ex_in_den = is_den;
assign ex_in_scale = pscale;
assign ex_in_tag = is_tag;

function [79:0] xform(input [79:0] a, input [79:0] b, input [3:0] f, input c, input sv);
    reg signed [17:0] e;
    begin
        e = $signed({ 3'd0, a[78:64] }) - 18'sd16383 - (sv ? 18'sd64 : 18'sd0) + (c ? 18'sd1 : 18'sd0);
        case (f)
        XF_CHS:   xform = { !a[79], a[78:0] };
        XF_ABS:   xform = { 1'b0, a[78:0] };
        XF_SETS:  xform = { sv, a[78:0] };
        XF_SGNB:  xform = { b[79], a[78:0] };
        XF_QUIET: xform = a | (80'd1 << 62);
        XF_XEXP:  xform = { 16'h403E, { 46{ e[17] } }, e };
        XF_SIG:   xform = { a[79], 15'h3FFF, a[63:0] };
        XF_MLOG:  xform = { 1'b0, c ? 15'h3FFE : 15'h3FFF, a[63:0] };
        XF_CHSC:  xform = { a[79] ^ c, a[78:0] };
        XF_SGNC:  xform = { c, a[78:0] };
        XF_SGNNC: xform = { !c, a[78:0] };
        default:  xform = a;
        endcase
    end
endfunction
wire [79:0] mv = xform(xa, xb, is_xf, is_xc, is_sv);

// classification of the IS operands
wire        xa_e0 = xa[78:64] == 15'd0, xa_em = xa[78:64] == 15'h7FFF, xa_mz = xa[63:0] == 64'd0;
wire        xb_e0 = xb[78:64] == 15'd0, xb_em = xb[78:64] == 15'h7FFF, xb_mz = xb[63:0] == 64'd0;
wire        xa_bad = !xa_e0 && !xa[63];
wire        xb_bad = !xb_e0 && !xb[63];
wire        xa_nan = xa_em && xa[63] && xa[62:0] != 63'd0;
wire        xb_nan = xb_em && xb[63] && xb[62:0] != 63'd0;
wire        xa_inf = xa_em && xa[63] && xa[62:0] == 63'd0;
wire        xb_inf = xb_em && xb[63] && xb[62:0] == 63'd0;

// store shortcut: FST / FSTP m32 / m64 rounded and packed here at IS, with its output started at once, for
//   - a normal whose rounded value is a normal of the format (exponent range below; the top exponent is left out, so
//     a round-up's carry out of the significand moves into the exponent and never overflows);
//   - a normal above the format's range that RC rounds to infinity (masked overflow: OE, PE, C1 = 1);
//   - a zero, an infinity, a quiet NaN (truncated, as fpu3n_dp's K_NA + PK).
// Packing is wiring (the exponent's rebias is one inverted bit); rounding is an increment of the packed image
// { exponent, fraction } (a carry out of the fraction is the exponent's + 1), by RC from the guard / sticky bits. It
// raises PE (inexact) / OE and sets C1 (rounded up) only. The ROUND still issues to fpu3n_ex (ex_in_v is not touched:
// timing); its result is dropped (tdead). Not in serial mode (the pops there wait for the result).
wire        sc_n64 = xa[78:64] >= 15'h3C01 && xa[78:64] <= 15'h43FD;
wire        sc_n32 = xa[78:64] >= 15'h3F81 && xa[78:64] <= 15'h407D;
wire        sc_z = xa_e0 && xa_mz;
wire        sc_m = xa_inf || (xa_nan && xa[62]);
wire        sc_rd = (cw[11:10] == 2'b00) || (cw[11:10] == 2'b10 && !xa[79]) || (cw[11:10] == 2'b01 && xa[79]);
wire        sc_vi = xa[63] && !xa_em && sc_rd && (is_fmt[1] ? xa[78:64] >= 15'h43FF : xa[78:64] >= 15'h407F);
wire        sc_x = sc_z || sc_m || sc_vi;
wire        sc_ok = sc_x || (xa[63] && (is_fmt[1] ? sc_n64 : sc_n32));
wire        sc = is_v && is_ex && is_obgo && is_dob && is_op == EX_ROUND && (is_fmt == 2'd1 || is_fmt == 2'd2) &&
                 !ser && sc_ok;
// guard, sticky, last kept bit (m64: 11 bits dropped; m32: 40); round up by RC (00 nearest even, 01 down, 10 up, 11 chop)
wire        sc_g  = is_fmt[1] ? xa[10] : xa[39];
wire        sc_s  = is_fmt[1] ? (xa[9:0] != 10'd0) : (xa[38:0] != 39'd0);
wire        sc_l  = is_fmt[1] ? xa[11] : xa[40];
wire        sc_pe = sc_vi || (!sc_x && (sc_g || sc_s));
wire        sc_up = !sc_x && ((cw[11:10] == 2'b00) ? (sc_g && (sc_s || sc_l)) : (sc_rd && cw[11:10] != 2'b11 && (sc_g || sc_s)));
// x + up as x[i] ^ (up & all ones below i), a parallel prefix (timing: about 4 LUT levels from xa, no carry chain):
// 4-bit blocks; per block "all ones" (a) and "every block below all ones" (b, a balanced AND); the round-up bit enters
// only the last LUT. It sees the raw packed bits; the special cases (no round-up there) replace its exponent field
// after it: 0 for a zero, all ones for an infinity / NaN / overflow, and the fraction 0 for an overflow.
wire [62:0] sc_x64 = { ~xa[74], xa[73:64], xa[62:11] };
wire [30:0] sc_x32 = { ~xa[71], xa[70:64], xa[62:40] };
wire        sc_u64 = sc_up && is_fmt[1], sc_u32 = sc_up && !is_fmt[1];
wire [15:0] sc_a64, sc_b64;
wire [7:0]  sc_a32, sc_b32;
wire [62:0] sc_i64;
wire [30:0] sc_i32;
genvar gs;
generate
    for (gs = 0; gs < 16; gs = gs + 1) begin : g_sc64b
        assign sc_a64[gs] = &sc_x64[((gs * 4 + 3) > 62 ? 62 : (gs * 4 + 3)) : gs * 4];
        if (gs == 0) begin : g0 assign sc_b64[gs] = 1'b1; end
        else begin : gn assign sc_b64[gs] = &sc_a64[gs - 1 : 0]; end
    end
    for (gs = 0; gs < 8; gs = gs + 1) begin : g_sc32b
        assign sc_a32[gs] = &sc_x32[((gs * 4 + 3) > 30 ? 30 : (gs * 4 + 3)) : gs * 4];
        if (gs == 0) begin : g0 assign sc_b32[gs] = 1'b1; end
        else begin : gn assign sc_b32[gs] = &sc_a32[gs - 1 : 0]; end
    end
    for (gs = 0; gs < 63; gs = gs + 1) begin : g_sc64
        if (gs % 4 == 0) begin : g0 assign sc_i64[gs] = sc_x64[gs] ^ (sc_u64 & sc_b64[gs / 4]); end
        else begin : gn assign sc_i64[gs] = sc_x64[gs] ^ (sc_u64 & sc_b64[gs / 4] & (&sc_x64[gs - 1 : (gs / 4) * 4])); end
    end
    for (gs = 0; gs < 31; gs = gs + 1) begin : g_sc32
        if (gs % 4 == 0) begin : g0 assign sc_i32[gs] = sc_x32[gs] ^ (sc_u32 & sc_b32[gs / 4]); end
        else begin : gn assign sc_i32[gs] = sc_x32[gs] ^ (sc_u32 & sc_b32[gs / 4] & (&sc_x32[gs - 1 : (gs / 4) * 4])); end
    end
endgenerate
wire [62:0] sc_p64 = { sc_z ? 11'h000 : (sc_m || sc_vi) ? 11'h7FF : sc_i64[62:52], sc_vi ? 52'd0 : sc_i64[51:0] };
wire [30:0] sc_p32 = { sc_z ? 8'h00 : (sc_m || sc_vi) ? 8'hFF : sc_i32[30:23], sc_vi ? 23'd0 : sc_i32[22:0] };
wire [31:0] sc_lo = is_fmt[1] ? sc_p64[31:0] : { xa[79], sc_p32 };
wire [31:0] sc_hi = { xa[79], sc_p64[62:32] };

// FBSTP: binary -> BCD (double dabble, 60 steps)
reg  [59:0] bbin;
reg  [71:0] bbcd;
reg  [5:0]  bstep;
reg         bsign;

// tag word (absolute registers)
reg  [15:0] tw;
always @* begin : twb
    integer j;
    for (j = 0; j < 8; j = j + 1) tw[j*2 +: 2] = empty[j] ? 2'd3 : rf_tags[rmap[j]*2 +: 2];
end

// ================================================================ W: the execution unit's result
wire [TW-1:0] w_tag;
wire [79:0] w_r;
wire        w_wr, w_c1, w_ccw, w_qrnd;
wire [5:0]  w_exc;
wire [2:0]  w_cc;
wire [63:0] w_q;
generate if (W_REG) begin : g_wreg
    reg          r_v, r_wr, r_c1, r_ccw, r_qrnd;
    reg [TW-1:0] r_tag;
    reg [79:0]   r_r;
    reg [5:0]    r_exc;
    reg [2:0]    r_cc;
    reg [63:0]   r_q;
    always @(posedge clk) begin
        r_v <= rst_n && ex_out_v; r_tag <= ex_out_tag; r_r <= ex_out_r; r_wr <= ex_out_wr; r_exc <= ex_out_exc;
        r_c1 <= ex_out_c1; r_cc <= ex_out_cc; r_ccw <= ex_out_ccw; r_q <= ex_out_q; r_qrnd <= ex_out_qrnd;
    end
    assign w_v = r_v, w_tag = r_tag, w_r = r_r, w_wr = r_wr, w_exc = r_exc, w_c1 = r_c1, w_cc = r_cc, w_ccw = r_ccw,
           w_q = r_q, w_qrnd = r_qrnd;
end else begin : g_wdir
    assign w_v = ex_out_v, w_tag = ex_out_tag, w_r = ex_out_r, w_wr = ex_out_wr, w_exc = ex_out_exc, w_c1 = ex_out_c1,
           w_cc = ex_out_cc, w_ccw = ex_out_ccw, w_q = ex_out_q, w_qrnd = ex_out_qrnd;
end endgenerate
wire [TBW-1:0] wt = tab[w_tag];
wire [4:0]  wt_wa = wt[4:0];
wire        wt_drf = wt[5], wt_dob = wt[6], wt_fl = wt[7], wt_c1q = wt[8];
wire [1:0]  wt_ccx = wt[10:9];
wire        wt_qs = wt[11], wt_cmp = wt[12], wt_fist = wt[13];
wire [1:0]  wt_fmt = wt[15:14];
wire        wt_obgo = wt[16];
wire [1:0]  wt_dpn = wt[18:17];
wire [2:0]  pql = w_q[2:0] + { 2'd0, w_qrnd };
wire        w_ok = wt_cmp ? w_ccw : (w_wr || (wt_fist && cw[0]));   // written (pops follow)

// ================================================================ the clock
always @* begin
    rf_we = 1'b0; rf_wa = is_wa; rf_wd = mv;
    if (w_v && wt_drf && w_wr) begin rf_we = 1'b1; rf_wa = wt_wa; rf_wd = w_r; end
    else if (is_go && is_mov && is_drf) rf_we = 1'b1;
end
wire        rf_tw = w_v && wt_drf && w_wr, rf_tm = is_go && is_mov && is_drf;   // (the two cases of rf_we above)
fpu3n_rf rf (.clk(clk), .we(rf_we), .wa(rf_wa), .wd(rf_wd), .ra(rd_ra), .rb(rd_rb), .qa(rf_qa), .qb(rf_qb),
             .tw_we(rf_tw), .tw_wa(wt_wa), .tw_d(w_r), .tm_we(rf_tm), .tm_wa(is_wa), .tm_d(mv), .tags(rf_tags));

// RD reads the register file as it is written this cycle (a result at W, or a move at IS): the micro-op behind a
// move, or behind an execution-unit result whose pending bit was cleared early (ex_pre_v), needs no extra cycle
wire        byp_a = rf_we && rf_wa == rd_ra, byp_b = rf_we && rf_wa == rd_rb;
wire [79:0] rf_ba = byp_a ? rf_wd : rf_qa;
wire [79:0] rf_bb = byp_b ? rf_wd : rf_qb;
// early wake-up: the pending bit of a register written by a fast result is cleared two cycles before its W (the
// reader's RD then meets the write: bypass above); W does not clear it again (tpre: a new writer may own it by then)
wire [TBW-1:0] pt = tab[ex_pre_tag];
wire        pre_clr = ex_pre_v && pt[5] && !tdead[ex_pre_tag];
reg  [NT-1:0] tpre;

integer i;
reg [7:0]  en_n;
reg [2:0]  top_n;
reg [16:0] p_set, p_clr;
reg [NT-1:0] t_set, t_clr;
reg [5:0]  f_or;
always @(posedge clk) begin
    ax_we <= 1'b0;
    img_we <= 5'd0;
    // (sys100 G5) the image's write data and address follow din in every cycle (start, from the ROM word, was in their
    // enable: -0.4 at 100 MHz); img_we decides. ISF_IMGW below overrides them
    img_wa[ih % 5] <= ih / 5; img_wd[ih % 5] <= din[15:0]; img_wa[ih1 % 5] <= ih1 / 5; img_wd[ih1 % 5] <= din[31:16];
    if (!rst_n) begin
        cw <= 16'h037F; flags <= 6'd0; sf <= 1'b0; { c3, c2, c1, c0 } <= 4'd0; top <= 3'd0; empty <= 8'hFF;
        for (i = 0; i < 8; i = i + 1) rmap[i] <= i[2:0];
        for (i = 0; i < 8; i = i + 1) rms[i] <= i[2:0];
        rms_ok <= 1'b1;
        fip <= 32'd0; fdp <= 32'd0; fcs <= 16'd0; fds <= 16'd0; fop <= 11'd0;
        a_v <= 1'b0; a_nin <= 5'd0; acc_hold <= 1'b0; cbusy <= 1'b0; sbusy <= 1'b0; out_skip <= 1'b0; outing <= 1'b0;
        nout <= 5'd0; o_n <= 5'd0;
        s_v <= 1'b0; s_pc <= IDLE_ADDR; lc <= 5'd0; kp <= 8'd0; uf <= 8'd0; uq <= 2'd0;
        uc_gt <= 1'b0; uc_wr <= 1'b0; q_rnd <= 1'b0; ser_wait <= 1'b0;
        rd_v <= 1'b0; is_v <= 1'b0; pend <= 17'd0; tbusy <= {NT{1'b0}}; tpre <= {NT{1'b0}}; tdead <= {NT{1'b0}}; tg <= {TW{1'b0}}; snapped <= 1'b0;
        bcd_run <= 1'b0; bcd_done <= 1'b0; fx_v <= 1'b0;
        c1_own_v <= 1'b0; cc_own_v <= 1'b0; c1_own_is <= 1'b0; cc_own_is <= 1'b0;
        pscale <= 18'sd0;
    end else begin
        if (fx_v) begin fip <= x_ip; fcs <= x_cs; fop <= x_op; if (fx_m) begin fdp <= x_dp; fds <= x_ds; end end
        fx_v <= disp && !a_ctrl;
        fx_m <= a_op[7:6] != 2'b11;
        rms_bad = 1'b0; en_n = empty; top_n = top; p_set = 17'd0; p_clr = 17'd0; t_set = {NT{1'b0}}; t_clr = {NT{1'b0}};
        f_or = 6'd0;

        // ---------------------------------------------------------------- ACC
        if (start) begin
            a_v <= 1'b1; a_op <= opcode; a_op16 <= op16; a_pm <= pm; a_ip <= ip; a_cs <= cs; a_dp <= dp; a_ds <= ds;
            a_n <= dec_n; a_wm <= dec_wm; a_load <= dec_load; a_ctrl <= dec_ctrl;
            a_nin <= din_valid ? 5'd1 : 5'd0;
            if (din_valid) pb[0] <= dec_wm[0] ? { 16'd0, din[15:0] } : din;
            sbusy <= dec_store || dec_ax;
            out_skip <= 1'b0;
        end else if (a_v && a_load && a_nin != a_n && din_valid) begin
            if (a_nin < 5'd7) pb[a_nin[2:0]] <= a_wm[a_nin] ? { 16'd0, din[15:0] } : din;
            else begin img_we[ih % 5] <= 1'b1; img_we[ih1 % 5] <= 1'b1; end
            a_nin <= a_nin + 5'd1;
        end

        // ---------------------------------------------------------------- output
        if (outing && dout_ack) begin
            nout <= nout + 5'd1;
            if (nout + 5'd1 >= o_n) outing <= 1'b0;
        end

        // ---------------------------------------------------------------- W
        if (w_v) begin
            t_clr[w_tag] = 1'b1;
            if (wt_drf && !tpre[w_tag]) p_clr[wt_wa] = 1'b1;
        end
        if (pre_clr) p_clr[pt[4:0]] = 1'b1;
        if (w_v && !tdead[w_tag]) begin         // (an aborted store's results: dropped)
            if (wt_fl) f_or = f_or | w_exc;
            if (wt_dob) begin
                if (w_wr) begin obuf[0] <= w_r[31:0]; obuf[1] <= w_r[63:32]; obuf[2] <= { 16'd0, w_r[79:64] }; end
                else begin                      // FIST out of range, IE masked: the integer indefinite
                    obuf[0] <= (wt_fmt == 2'd0) ? 32'h0000_8000 : (wt_fmt == 2'd1) ? 32'h8000_0000 : 32'h0;
                    obuf[1] <= 32'h8000_0000;
                end
            end
            if (wt_obgo) begin
                if (w_ok) begin outing <= 1'b1; nout <= 5'd0; o_n <= c_n; o_wm <= c_wm; sbusy <= 1'b0; end
                else begin out_skip <= 1'b1; sbusy <= 1'b0; end
            end
            if (c1_own_v && !c1_own_is && c1_own_t == w_tag) begin
                c1 <= wt_c1q ? pql[0] : (w_c1 & w_exc[5]);
                c1_own_v <= 1'b0;
            end
            if (cc_own_v && !cc_own_is && cc_own_t == w_tag) begin
                cc_own_v <= 1'b0;
                if (wt_ccx == CCX_Q) { c3, c2, c0 } <= { pql[1], 1'b0, pql[2] };
                else if (w_ccw) { c3, c2, c0 } <= w_cc;
                else if (w_exc[0]) { c3, c2, c0 } <= 3'b111;
            end
            if (wt_ccx == CCX_UC) begin uc_gt <= w_cc == 3'b000; uc_wr <= w_wr; end
            if (wt_qs) begin qsave <= w_q; q_rnd <= w_qrnd; end
            if (wt_dpn != 2'd0 && w_ok) begin
                en_n[top] = 1'b1;
                if (wt_dpn == 2'd2) en_n[top + 3'd1] = 1'b1;
                top_n = top + { 1'b0, wt_dpn }; rms_bad = 1'b1;
            end
        end


        // ---------------------------------------------------------------- IS
        if (is_go || !is_v) is_v <= 1'b0;
        if (rd_v && rd_free) begin
            is_v <= 1'b1;
            xa <= src_a(rd_asel, rf_ba); xb <= src_b(rd_bsel, rf_bb);
            is_act <= rd_act; is_op <= rd_op; is_fmt <= rd_fmt; is_cwk <= rd_cwk; is_den <= rd_den;
            is_xf <= rd_xf; is_xc <= rd_xc; is_sv <= rd_sv; is_isf <= rd_isf; is_obgo <= rd_obgo;
            is_dob <= rd_dob; is_drf <= rd_drf; is_wa <= rd_wa; is_tag <= rd_tag; is_e0 <= rd_e0;
            is_ri <= rd_ri; is_k <= rd_k;
        end
        if (bcd_done) bcd_done <= 1'b0;
        if (is_v && is_isf == ISF_BCDS && !bcd_run && !bcd_done) begin
            bcd_run <= 1'b1; bbin <= xa[59:0]; bbcd <= 72'd0; bstep <= 6'd0; bsign <= xa[79];
        end
        if (bcd_run) begin : dabble                // 2 bits a cycle (30 steps)
            reg [71:0] d, d2;
            integer di;
            d = bbcd;
            for (di = 0; di < 18; di = di + 1)
                if (d[di*4 +: 4] >= 4'd5) d[di*4 +: 4] = d[di*4 +: 4] + 4'd3;
            d2 = { d[70:0], bbin[59] };
            for (di = 0; di < 18; di = di + 1)
                if (d2[di*4 +: 4] >= 4'd5) d2[di*4 +: 4] = d2[di*4 +: 4] + 4'd3;
            bbcd <= { d2[70:0], bbin[58] };
            bbin <= { bbin[57:0], 2'b00 };
            bstep <= bstep + 6'd1;
            if (bstep == 6'd29) begin
                obuf[0] <= { d2[30:0], bbin[58] };
                obuf[1] <= d2[62:31];
                obuf[2] <= { 16'd0, bsign, 7'd0, d2[70:63] };
                bcd_run <= 1'b0; bcd_done <= 1'b1;
            end
        end
        if (is_go) begin
            if (is_mov) begin
                if (is_dob) begin obuf[0] <= mv[31:0]; obuf[1] <= mv[63:32]; obuf[2] <= { 16'd0, mv[79:64] }; end
            end
            case (is_isf)
            ISF_XAM: begin
                if (c1_own_v && c1_own_is) begin c1 <= xa[79]; c1_own_v <= 1'b0; end
                if (cc_own_v && cc_own_is) begin
                    cc_own_v <= 1'b0;
                    if (is_e0)                 { c3, c2, c0 } <= 3'b101;
                    else if (xa_em)            { c3, c2, c0 } <= !xa[63] ? 3'b000 : (xa[62:0] == 63'd0) ? 3'b011 : 3'b001;
                    else if (xa_e0)            { c3, c2, c0 } <= xa_mz ? 3'b100 : 3'b110;
                    else if (!xa[63])          { c3, c2, c0 } <= 3'b000;
                    else                       { c3, c2, c0 } <= 3'b010;
                end
            end
            ISF_ENV, ISF_ENVM: begin : env
                reg [15:0] hx;
                hx = c_op16 ? 16'h0000 : 16'hFFFF;
                obuf[0] <= { hx, cw }; obuf[1] <= { hx, sw }; obuf[2] <= { hx, tw };
                if (c_op16) begin
                    if (c_pm) begin
                        obuf[3] <= { 16'd0, fip[15:0] }; obuf[4] <= { 16'd0, fcs };
                        obuf[5] <= { 16'd0, fdp[15:0] }; obuf[6] <= { 16'd0, fds };
                    end else begin
                        obuf[3] <= { 16'd0, fip[15:0] }; obuf[4] <= { 16'd0, fip[19:16], 1'b0, fop };
                        obuf[5] <= { 16'd0, fdp[15:0] }; obuf[6] <= { 16'd0, fdp[19:16], 12'd0 };
                    end
                end else begin
                    if (c_pm) begin
                        obuf[3] <= fip; obuf[4] <= { 5'd0, fop, fcs };
                        obuf[5] <= fdp; obuf[6] <= { 16'hFFFF, fds };
                    end else begin
                        obuf[3] <= { 16'hFFFF, fip[15:0] }; obuf[4] <= { 4'd0, fip[31:16], 1'b0, fop };
                        obuf[5] <= { 16'hFFFF, fdp[15:0] }; obuf[6] <= { 4'd0, fdp[31:16], 12'd0 };
                    end
                end
                if (is_isf == ISF_ENVM) cw[5:0] <= 6'h3F;
            end
            ISF_IMGW: begin
                img_we <= 5'h1F;
                for (i = 0; i < 5; i = i + 1) begin img_wa[i] <= is_ri; img_wd[i] <= xa[i*16 +: 16]; end
            end
            ISF_CWOUT: obuf[0] <= { 16'd0, cw };
            ISF_SWOUT: obuf[0] <= { 16'd0, sw };
            ISF_AXOUT: begin ax <= sw; ax_we <= 1'b1; sbusy <= 1'b0; end
            ISF_SCALEN: begin : scalen
                reg signed [17:0] e1u;
                reg [15:0] t;
                e1u = $signed({ 3'd0, xb[78:64] }) - 18'sd16383;
                t = xb[63:48] >> (4'd15 - e1u[3:0]);
                if (xb_e0 || e1u < 0) pscale <= 18'sd0;
                else if (e1u >= 18'sd16) pscale <= xb[79] ? -18'sd65535 : 18'sd65535;
                else pscale <= xb[79] ? -$signed({ 2'b00, t }) : $signed({ 2'b00, t });
            end
            ISF_PREMD: begin : premd
                reg signed [17:0] d;
                reg [6:0] n;
                d = ($signed({ 3'd0, xa[78:64] }) - (ka_den ? 18'sd64 : 18'sd0)) -
                    ($signed({ 3'd0, xb[78:64] }) - (kb_den ? 18'sd64 : 18'sd0));
                n = (d >= 18'sd64) ? (7'd32 + { 2'd0, d[4:0] }) : d[6:0];
                pscale <= { 9'd0, d == -18'sd1, d >= 18'sd64, n };
                p_ltm1 <= d < -18'sd1; p_eqm1 <= d == -18'sd1; p_ge64 <= d >= 18'sd64;
            end
            ISF_TRIGD: pscale <= is_k[0] ? { 9'd0, 1'b1, 8'd0 } : { 11'd0, xa[70:64] - 7'd127 };
            ISF_TRIGQ: begin : trigq
                reg [1:0] q;
                q = qsave[1:0] + { 1'b0, q_rnd };
                uq <= uf[UF_USX] ? 2'd0 - q : q;
            end
            ISF_UQ0: uq <= 2'd0;
            ISF_CLS: begin
                ka_zero <= xa_e0 && xa_mz; ka_den <= xa_e0 && !xa_mz; ka_inf <= xa_inf; ka_nan <= xa_nan;
                ka_snb <= (xa_nan && !xa[62]) || xa_bad; ka_nb <= xa_nan || xa_bad; ka_bad <= xa_bad;
                ka_sign <= xa[79]; ka_big63 <= xa[78:64] >= 15'd16446; ka_lthalf <= xa[78:64] < 15'd16382;
                ka_lt1 <= xa[78:64] < 15'd16383;
                ka_gt1 <= xa[78:64] > 15'h3FFF || (xa[78:64] == 15'h3FFF && xa[63:0] != 64'h8000_0000_0000_0000);
                ka_one <= xa == { 1'b0, 15'h3FFF, 64'h8000_0000_0000_0000 };
                ka_big0 <= xa[63:0] > 64'hB504F333F9DE6484; ka_gtp4 <= xa[63:0] > 64'hC90FDAA22168C235;
                kb_zero <= xb_e0 && xb_mz; kb_den <= xb_e0 && !xb_mz; kb_inf <= xb_inf; kb_nan <= xb_nan;
                kb_bad <= xb_bad; kb_sign <= xb[79];
            end
            default: ;
            endcase
            if (is_obgo && (!is_ex || sc)) begin
                outing <= 1'b1; nout <= 5'd0; o_n <= c_n; o_wm <= c_wm; sbusy <= 1'b0;
            end
            if (sc) begin
                obuf[0] <= sc_lo; obuf[1] <= sc_hi;
                if (c1_own_v && !c1_own_is && c1_own_t == is_tag) begin c1 <= sc_up || sc_vi; c1_own_v <= 1'b0; end
                f_or = f_or | { sc_pe, 1'b0, sc_vi, 3'd0 };
            end
        end

        // ---------------------------------------------------------------- S
        // (sys100 P3) the pointers before the dispatched instruction: copied the clock after its dispatch (they hold the last
        // one's then), without disp in front of 107 enables
        disp_q <= disp;
        // the memory operand, converted to the register format by its type (raw: m80, BCD, control words). (sys100 Q3) loaded the
        // clock after the dispatch (disp was its 80 enables, -0.26 at 100 MHz): RD reads it a clock later still, the words that
        // look at it before (raw formats) take mbs. The pieces but the first (pb0_q) stand still that long.
        if (disp) mt_q <= a_mt;
        if (disp_q) begin
            case (mt_q)
            3'd1:    mb <= cv32(pb0_q);
            3'd2:    mb <= cv64({ pb[1], pb0_q });
            3'd3:    mb <= { 16'h403E, { 48{ pb0_q[15] } }, pb0_q[15:0] };
            3'd4:    mb <= { 16'h403E, { 32{ pb0_q[31] } }, pb0_q };
            3'd5:    mb <= { 16'h403E, pb[1], pb0_q };
            default: mb <= { pb[2][15:0], pb[1], pb0_q };
            endcase
        end
        if (disp_q) begin k_fip <= fip; k_fcs <= fcs; k_fop <= fop; k_fdp <= fdp; k_fds <= fds; end
        if (!s_v) begin s_v <= 1'b1; s_pc <= IDLE_ADDR; end
        else if (s_go) s_pc <= ua;
        if (disp) begin
            if (!start) a_v <= 1'b0;
            c_op <= a_op; c_op16 <= a_op16; c_pm <= a_pm; c_n <= a_n; c_wm <= a_wm;
            c_md  <= (a_op[10:8] == 3'd0 || a_op[10:8] == 3'd1) ? (pb[0][30:23] == 8'd0 && pb[0][22:0] != 23'd0) :
                     (pb[1][30:20] == 11'd0 && { pb[1][19:0], pb[0] } != 52'd0);
            c_msn <= (a_op[10:8] == 3'd0 || a_op[10:8] == 3'd1) ?
                         (pb[0][30:23] == 8'hFF && pb[0][22:0] != 23'd0 && !pb[0][22]) :
                         (pb[1][30:20] == 11'h7FF && { pb[1][19:0], pb[0] } != 52'd0 && !pb[1][19]);
            snapped <= 1'b0;
            cbusy <= a_ctrl;
            if (a_op[7:6] != 2'b11 && (a_op[10:8] == 3'd1 || a_op[10:8] == 3'd5) && a_op[5:3] == 3'd4) acc_hold <= 1'b1;
        end else if (s_v && u_idle && !rd_v && !is_v) acc_hold <= 1'b0;
        if (!disp && s_v && u_idle) cbusy <= 1'b0;

        if (s_go) begin
            if (u_seq == SEQ_LOOP && !fault && lc != 5'd0) lc <= lc - 5'd1;
            ser_wait <= eff && ser && u_ex && u_fl;
        end else if (quiet) ser_wait <= 1'b0;
        // a store's state before it changes anything (its first micro-op, after the drain; also when it faults)
        if (s_go && u_snap) begin
            k_cw <= cw; k_flags <= flags; k_sf <= sf; k_c <= { c3, c2, c1, c0 }; k_top <= top; k_empty <= empty;
            snapped <= 1'b1;
        end
        // (sys100 P3) FNINIT's / FLDENV's pointers: these words read no register and check no stack mark, so their go does not
        // need the pending bits (top -> rmap -> pend -> s_go -> the pointers' enables was -0.35 at 100 MHz)
        if (env_go && u_rnf == RNF_FINIT) begin fip <= 32'd0; fdp <= 32'd0; fcs <= 16'd0; fds <= 16'd0; fop <= 11'd0; end
        if (env_go && u_rnf == RNF_FLDENV) begin
            if (c_pm) begin
                fip <= c_op16 ? { 16'd0, pb[3][15:0] } : pb[3];
                fcs <= pb[4][15:0];
                if (!c_op16) fop <= pb[4][26:16];
                fdp <= c_op16 ? { 16'd0, pb[5][15:0] } : pb[5];
                fds <= pb[6][15:0];
            end else if (c_op16) begin
                fip <= { 12'd0, pb[4][15:12], pb[3][15:0] }; fop <= pb[4][10:0];
                fdp <= { 12'd0, pb[6][15:12], pb[5][15:0] };
            end else begin
                fip <= { pb[4][27:12], pb[3][15:0] }; fop <= pb[4][10:0];
                fdp <= { pb[6][27:12], pb[5][15:0] };
            end
        end
        if (eff) begin
            // stack marks and top (deferred: the pops of an operation that may not write - serial mode)
            if (!u_defer) begin
                if (u_mk1[3]) case (u_mk1[2:1])
                    2'd0: en_n[ab0] = u_mk1[0];
                    2'd1: en_n[ab1] = u_mk1[0];
                    2'd2: en_n[abn] = u_mk1[0];
                    default: en_n[abi] = u_mk1[0];
                    endcase
                if (u_mk2 == 2'd1) en_n[ab0] = 1'b1;
                if (u_mk2 == 2'd2) en_n[ab1] = 1'b1;
                top_n = top + ((u_td == 2'd3) ? 3'd7 : { 1'b0, u_td });
            end
            if (u_rnf == RNF_XCH) begin rmap[ab0] <= sli; rmap[abi] <= sl0; end
            if (u_rnf == RNF_FLDCW) cw <= mbs[15:0];
            if (u_rnf == RNF_FINIT) begin
                cw <= 16'h037F; f_or = 6'd0; flags <= 6'd0; sf <= 1'b0; { c3, c2, c1, c0 } <= 4'd0;
                top_n = 3'd0; en_n = 8'hFF; rms_bad = 1'b1;
            end
            if (u_rnf == RNF_FCLEX) begin flags <= 6'd0; sf <= 1'b0; end
            if (u_rnf == RNF_FLDENV) begin
                cw <= pb[0][15:0];
                flags <= pb[1][5:0]; sf <= pb[1][6];
                c0 <= pb[1][8]; c1 <= pb[1][9]; c2 <= pb[1][10]; c3 <= pb[1][14];
                top_n = pb[1][13:11]; rms_bad = 1'b1;
                for (i = 0; i < 8; i = i + 1) en_n[i] = pb[2][i*2 +: 2] == 2'd3;
                c1_own_v <= 1'b0; cc_own_v <= 1'b0;
            end
            f_or = f_or | u_setf[5:0];
            if (u_setf[6]) sf <= 1'b1;
            // C1 / CC
            case (u_c1op)
            C1_ZERO: begin c1 <= 1'b0; c1_own_v <= 1'b0; end
            C1_ONE:  begin c1 <= 1'b1; c1_own_v <= 1'b0; end
            C1_EX, C1_Q: begin c1_own_v <= 1'b1; c1_own_is <= 1'b0; c1_own_t <= tg; end
            default: ;
            endcase
            case (u_ccop)
            CC_SET:   begin { c3, c2, c0 } <= u_ccv; cc_own_v <= 1'b0; end
            CC_SETC2: c2 <= u_ccv[1];
            CC_EX, CC_Q: begin cc_own_v <= 1'b1; cc_own_is <= 1'b0; cc_own_t <= tg; end
            default: ;
            endcase
            if (u_isf == ISF_XAM) begin
                c1_own_v <= 1'b1; c1_own_is <= 1'b1; cc_own_v <= 1'b1; cc_own_is <= 1'b1;
            end
            case (u_aux)
            AUX_SETLC: lc <= u_k[4:0];
            AUX_HSET:  begin kp <= u_k + 8'd1; lc <= u_tgt[4:0]; end
            AUX_KPINC: kp <= kp + 8'd1;
            AUX_SETUF: uf <= (uf & ~u_tgt[7:0]) | (u_k & u_tgt[7:0]);
            default: ;
            endcase
            if (u_skp) begin out_skip <= 1'b1; sbusy <= 1'b0; end
            if (u_obgo && !u_pipe) begin
                outing <= 1'b1; nout <= 5'd0; o_n <= c_n; o_wm <= c_wm; sbusy <= 1'b0;
            end
            if (u_ex) begin
                t_set[tg] = 1'b1; tg <= tg + 1'b1;
            end
            if (u_ex && fd[5]) p_set[fd[4:0]] = 1'b1;     // (a move: no pending bit - RD's bypass covers it)
        end

        // ---------------------------------------------------------------- RD
        if (rd_free) rd_v <= 1'b0;
        if (eff && u_pipe) begin
            rd_v <= 1'b1;
            rd_act <= u_act; rd_op <= u_exop; rd_fmt <= u_fmt; rd_cwk <= u_cwk; rd_den <= u_den;
            rd_asel <= u_asel; rd_bsel <= u_bsel; rd_ra <= fa[4:0]; rd_rb <= fb[4:0];
            rd_xf <= u_xf; rd_xc <= cnd; rd_sv <= u_sv; rd_isf <= u_isf; rd_obgo <= u_obgo;
            rd_dob <= u_dob; rd_drf <= fd[5]; rd_wa <= fd[4:0]; rd_tag <= tg; rd_e0 <= empty[ab0];
            rd_ri <= u_i; rd_k <= u_k;
        end

        empty <= en_n; top <= top_n;
        if (!rms_ok) begin
            for (i = 0; i < 8; i = i + 1) rms[i] <= rmap[top + i[2:0]];
            if (eff && (u_rnf == RNF_XCH || u_td != 2'd0)) rms_bad = 1'b1;
        end else if (eff) begin
            if (u_rnf == RNF_XCH) begin rms[0] <= rms[c_op[2:0]]; rms[c_op[2:0]] <= rms[0]; end
            else if (!u_defer) for (i = 0; i < 8; i = i + 1)
                case (u_td)
                2'd1: rms[i] <= rms[(i + 1) & 7];
                2'd2: rms[i] <= rms[(i + 2) & 7];
                2'd3: rms[i] <= rms[(i + 7) & 7];
                default: ;
                endcase
        end
        rms_ok <= !(rms_bad || (abort && snapped));
        if (!(eff && (u_rnf == RNF_FINIT || u_rnf == RNF_FCLEX || u_rnf == RNF_FLDENV))) flags <= flags | f_or;
        pend <= (pend & ~p_clr) | p_set;
        tbusy <= (tbusy & ~t_clr) | t_set;
        tpre <= (tpre & ~t_clr) | (pre_clr ? ({ {(NT-1){1'b0}}, 1'b1 } << ex_pre_tag) : {NT{1'b0}});

        // ---------------------------------------------------------------- abort (a store the CPU undid)
        // It may come before the store ran, while it runs, or after it finished: the micro-ops are flushed, results
        // still in the execution unit dropped (tdead), and the state restored if the store had begun (snapped).
        tdead <= (tdead & ~t_clr) | (abort ? (tbusy & ~t_clr) : {NT{1'b0}}) |
                 ((is_go && sc) ? ({ {(NT-1){1'b0}}, 1'b1 } << is_tag) : {NT{1'b0}});
        if (abort) begin
            outing <= 1'b0; a_v <= 1'b0; sbusy <= 1'b0; acc_hold <= 1'b0; cbusy <= 1'b0;
            s_v <= 1'b0; rd_v <= 1'b0; is_v <= 1'b0; pend <= 17'd0; ser_wait <= 1'b0;
            bcd_run <= 1'b0; bcd_done <= 1'b0; c1_own_v <= 1'b0; cc_own_v <= 1'b0;
            if (snapped) begin
                cw <= k_cw; flags <= k_flags; sf <= k_sf; { c3, c2, c1, c0 } <= k_c; top <= k_top; empty <= k_empty;
            end
            if (!a_v) begin
                if (disp_q) begin fip <= fip; fdp <= fdp; fcs <= fcs; fds <= fds; fop <= fop; end
                else begin fip <= k_fip; fdp <= k_fdp; fcs <= k_fcs; fds <= k_fds; fop <= k_fop; end
            end
        end
    end
end

// (F3) the copies of the ACC registers; (F4) the tag table's entry for the next tag, written while that tag is free (the
// word that takes it is the last one written: s_go needs !tbusy[tg])
always @(posedge clk) begin
    x_ip <= a_ip; x_dp <= a_dp; x_cs <= a_cs; x_ds <= a_ds; x_op <= a_op;
    if (!tbusy[tg]) tab[tg] <= u_tab;
end

// synthesis translate_off
// the store shortcut against the datapath: its (dropped) ROUND result must be the same image, flags and C1
reg  [NT-1:0] scv;
reg  [63:0] scd [0:NT-1];
reg  [1:0]  scf [0:NT-1];
reg  [2:0]  scx [0:NT-1];
integer     sc_n = 0, sc_bad = 0;
always @(posedge clk) begin
    if (!rst_n) scv <= {NT{1'b0}};
    else begin
        if (w_v && scv[w_tag]) begin
            scv[w_tag] <= 1'b0;
            if (!w_wr || w_exc != { scx[w_tag][0], 1'b0, scx[w_tag][2], 3'd0 } || w_c1 != scx[w_tag][1] ||
                ((scf[w_tag] == 2'd1) ? (w_r[31:0] != scd[w_tag][31:0]) : (w_r[63:0] != scd[w_tag]))) begin
                sc_bad = sc_bad + 1;
                $display("[fpu3n] ERROR %0t store shortcut: fmt %0d got %h pe %b c1 %b, the datapath %h wr %b exc %b c1 %b",
                         $time, scf[w_tag], scd[w_tag], scx[w_tag][0], scx[w_tag][1], w_r[63:0], w_wr, w_exc, w_c1);
            end
        end
        if (is_go && sc) begin scv[is_tag] <= 1'b1; scd[is_tag] <= { sc_hi, sc_lo }; scf[is_tag] <= is_fmt; scx[is_tag] <= { sc_vi, sc_up || sc_vi, sc_pe }; sc_n = sc_n + 1; end
    end
end
final if (sc_n != 0) $display("[fpu3n] store shortcut: %0d taken, %0d differences", sc_n, sc_bad);
// synthesis translate_on

`ifdef FPU3N_TRACE
// synthesis translate_off
always @(posedge clk) begin
    if (start) $display("[fpu3n] %0t start %h din %b %h", $time, opcode, din_valid, din);
    if (abort) $display("[fpu3n] %0t abort", $time);
    if (s_v && !u_idle && s_go) $display("[fpu3n] %0t pc %0d fault %b", $time, s_pc, fault);
    if (ex_in_v) $display("[fpu3n] %0t ex op %0d tag %0d", $time, ex_in_op, ex_in_tag);
    if (ex_out_v) $display("[fpu3n] %0t ex out tag %0d wr %b", $time, ex_out_tag, ex_out_wr);
    if (out_valid && dout_ack) $display("[fpu3n] %0t piece %h", $time, dout);
end
// synthesis translate_on
`endif
assign ser_busy = ser && (!(s_v && u_idle) || !quiet || ser_wait);
assign idle = s_v && u_idle && !a_v && !acc_hold && quiet && !bcd_run;

`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) hz_reg / fault the old way (from fa / fb / fd and the absolute stack positions), whenever S holds a word
wire        hz_reg_o = u_pipe && ((fa[5] && pend[fa[4:0]]) || (fb[5] && pend[fb[4:0]]) ||
                                  (u_act != ACT_NONE && fd[5] && pend[fd[4:0]]));
wire        fault_o  = |(u_chk & { c_msn, c_md, !empty[abn], empty[abi], empty[ab1], empty[ab0] });
integer t85_n = 0;
always @(negedge clk) if (rst_n && s_v && (hz_reg !== hz_reg_o || fault !== fault_o) && t85_n < 20) begin
    t85_n = t85_n + 1;
    $display("[t85] ERROR fpu3n_ctl S: hz_reg %b / %b, fault %b / %b (pc %h) at %0t", hz_reg, hz_reg_o, fault, fault_o, s_pc, $time);
end
// synthesis translate_on
`endif
endmodule
