// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_exec: stage E of core 3 (docs/CORE3_PIPELINE.md sections 4, 5, 8): the one-cycle ALU (c3_alu), the multi-cycle
// unit (c3_slow: rare ALU functions, multiply, divide), flags, branch / loop / string-exit resolution, store data.
//
// Operands: A and B are E's registers (read in A1, refreshed from W on the way) or W's result register - the
// previous micro-op's result. Which one is decided at the edge before (registered): the operand mux has register
// selects only. The ALU's operands are one 4:1 mux each (`e_as` / `e_bs`: E's prepared operand - high byte moved
// down, immediate in place - W's result, W's register step, the loaded value): one logic level. The shift count is
// a register (`e_cnt`). A micro-op that would need W's result moved (a high-byte operand) or as its shift count
// holds a cycle instead (`e_stl`) and takes it from its refreshed registers. While E holds, its bypass selects
// follow W (W's result can still change: an IN's data arrives in W), so the operands are current when E fires.
// The loaded value is E's data register (filled in M, or here when the result was late: E holds while a load's
// result is outstanding - registered `pend` / `have`).
// E keeps the speculative EFLAGS image (`e_ef`): every flag writer passes through E in order and updates it as it
// moves to W; a flush (registered, from W) never lets a killed micro-op update it. W commits E's image.
// A taken branch (also a loop, or a string's exit to the next instruction) is registered into W and W's flush
// register restarts the front end from the next cycle.
// Slow operations (C_SLOW, C_MUL, C_DIV) start c3_slow from E's registers and hold E until its registered `done`.
`include "c3_defs.vh"
module c3_exec(
    input               clk,
    input               rst_n,
    input               flush,
    // M -> E
    input               m_go,
    input       [`UW-1:0] m_u,
    input       [31:0]  m_lin, m_res, m_spv, me_va, me_vb,
    input               m_rok,
    input       [37:0]  m_sc,
    input               me_pend, me_use, me_have,
    input       [63:0]  me_data,
    input               me_slow,            // (step 3 paging) the load's translation was not good
    input               me_fe,              // (step 4) the load's data is W's store data (w_sd) in E's first cycle
    input               me_ff,
    input       [1:0]   me_fsh,             // (cyc) the load's bytes start this far into W's store data              // (cyc) ... and W's result equals it: the loaded operand is W's result then
    input       [31:0]  w_sd,
    // stage control
    input               hold_e,
`ifdef PROFILE_WHY
    output              why_ld, why_sl,     // (PROFILE_WHY: c3_why) E waits for its load / the slow unit
`endif
    output              own_e,
    output reg          e_v,
    output              e_go,               // E's micro-op moves to W this cycle
    output      [`SW-1:0] s_e,
    output              e_st,
    output reg  [37:0]  e_sc,
    output              e_wait,             // a load result is outstanding for E
    // W's result (bypass)
    input       [`SW-1:0] s_w,
    // memory pipe results
    input               mp_ld_done,
    input       [63:0]  mp_ld_data,
    input               mp_ld_slow,         // (step 3 paging)
    // to W
    output reg  [`UW-1:0] e_u,
    output reg  [31:0]  e_lin, e_spv,
    output      [31:0]  x_res,              // the destination register's new value (partial writes merged)
    output      [31:0]  x_sd,               // store data
    output      [31:0]  x_fl,               // EFLAGS after the micro-op
    output              x_taken,
    output      [31:0]  x_tgt,
    output              x_rd,               // (step 4) the front end must restart (a mispredicted / unpredicted jump) ...
    output      [31:0]  x_rdt,              // ... at this EIP
    output      [31:0]  x_x,                // OUT data, IN's old destination, MOV CR value
    output      [15:0]  x_y,                // I/O port, selector
    output      [63:0]  x_ld,
    output              x_exc,              // the micro-op raises an exception (C_DIV #DE, C_BOUND #BR, C_EXC)
    output      [25:0]  x_ev,
    output              x_nost,
    input               rsu_now,            // (step 3) a restart without undo: EFLAGS from the committed copy
    input       [31:0]  ef_cm,             // (step 3) the store is dropped (the accessed bit was set already)               // (step 3) ... which: { trap (the return address is NXT), error code pushed,
                                            //  error code[15:0], vector[7:0] }
    input       [15:0]  idtr_limit,         // (step 3) system state for C_CHK (stable: written by serializing micro-ops)
    input       [1:0]   cpl,
    input       [31:0]  gdtr_base, ldt_base, tr_base,
    input       [15:0]  gdtr_limit, ldt_limit, tr_limit, tr_sel,
    input               tr32,               // the TSS is a 32-bit one
`ifdef CPU586
    input               cr4_tsd,            // (CPU586) CR4.TSD: RDTSC at CPL > 0 -> #GP(0) (C_CHK 14)
`endif
    input               ev_soft,            // the event being delivered is INT n / INT3 / INTO
    input               ev_intn,            // ... INT n (CD): V86 mode with IOPL < 3 -> #GP(0)
    input               undo,               // (step 3) W restarts an instruction: EFLAGS back to the checkpoint's
    input       [31:0]  ef_ck,
    output reg          e_slow,             // (step 3 paging) to W: walk and restart this load
    // (cyc) global history: taken table jumps that went through E (2 bits of the last byte each), and the
    // conditional ones' outcomes for the pattern table (with the history before them)
    output reg  [5:0]   gh_e,
    output reg          ph_v, ph_tk,
    output reg  [9:0]   ph_nx,
    output reg  [5:0]   ph_gh
);
reg  [31:0] e_va, e_vb, e_res;
reg         e_rok, e_pend, e_use, e_have;
reg  [63:0] e_data;
reg         e_bar, e_bas, e_bbr, e_bbs;   // operand A / B from W's result / W's register step
reg  [31:0] e_ef;                       // EFLAGS (speculative: after every micro-op that has gone to W)
reg         e_sst, e_sdn;               // slow operation started / done
reg         e_swt;                      // (cyc) E waits for the slow unit (cleared as `done` rises: a register)
reg  [31:0] e_ao, e_bo;                 // the prepared ALU operands (high byte moved down; B: the immediate)
reg  [1:0]  e_as, e_bs;                 // ALU operand select: 0 prepared, 1 W's result, 2 W's register step, 3 loaded value
reg  [4:0]  e_cnt;                      // shift count
reg         e_stl;                      // hold one cycle: an operand from W that the one-level mux cannot give
reg         e_ralu;                     // the result is the fast ALU's
reg  [3:0]  e_rsel;                     // ... else (R_*)
reg  [1:0]  e_wsz;                      // the write size (merge)
reg         e_slw;                      // a slow-unit operation
reg         e_fa;                       // (step 4) C_ALU writing the flags
reg         e_fws;                      // (step 4) take the load's data from W's store (me_fe), then go
reg  [1:0]  e_fsh;
reg         e_ffw;                      // (cyc) me_ff: the operand is W's result in the first cycle; w_sd is kept (a hold)
reg         e_pc;                       // (step 4) a near jump decoded by the table (predictable: checked against PT / PTG)
reg         e_eqn;                      // (step 4) PTG = NXT
reg  [31:0] e_pnx;                      // (step 4) where the front end went on: PT ? PTG : NXT
localparam [3:0] R_B = 4'd0, R_MOVX = 4'd1, R_SLO = 4'd2, R_SHI = 4'd3, R_LIN = 4'd4, R_CC = 4'd5, R_NXT = 4'd6,
                 R_FL = 4'd7, R_SIGN = 4'd8, R_CMOV = 4'd9, R_CPUID = 4'd10, R_SALC = 4'd11, R_SYS = 4'd12;

wire [5:0]  cls  = e_u[`U_CLS];
wire [1:0]  sz   = e_u[`U_SZ];
wire        e_ld = e_u[`U_MEM] == `M_LD || e_u[`U_MEM] == `M_RMW;
wire        rdy  = ~e_ld || (e_have && ~e_pend);
wire [5:0]  e_fl = { e_ef[11], e_ef[7], e_ef[6], e_ef[4], e_ef[2], e_ef[0] };    // { OF, SF, ZF, AF, PF, CF }
`ifdef PROFILE_WHY
assign why_ld = ~rdy;
assign why_sl = e_swt;
`endif
assign own_e  = e_v && (~rdy || e_fws || e_stl || e_swt);
assign e_go   = e_v && ~hold_e && ~flush;
assign e_wait = e_v && e_pend;
assign e_st   = e_v && (e_u[`U_MEM] == `M_ST || e_u[`U_MEM] == `M_RMW);
assign s_e    = { e_v, e_u[`U_WR], e_u[`U_RD], e_rok, e_u[`U_SPW], e_u[`U_SPR], e_res, e_spv };

// operands
wire [31:0] w_res = s_w[`S_RES], w_spv = s_w[`S_SPV];
wire [31:0] A    = e_bar ? w_res : e_bas ? w_spv : e_va;
wire [31:0] B    = e_bbr ? w_res : e_bbs ? w_spv : e_vb;
wire [31:0] ld   = e_data[31:0];
function [31:0] opmux(input [1:0] s, input [31:0] p, input [31:0] r, input [31:0] sp, input [31:0] l);
    opmux = s == 2'd0 ? p : s == 2'd1 ? r : s == 2'd2 ? sp : l;
endfunction
wire [31:0] Aop  = opmux(e_as, e_ao, w_res, w_spv, ld);
wire [31:0] Bop  = opmux(e_bs, e_bo, w_res, w_spv, ld);
wire [31:0] imm  = e_u[`U_IMM];

wire [31:0] alu_r;
wire [5:0]  alu_f, alu_m;
c3_alu alu(.op(e_u[`U_OP]), .sz(sz), .a(Aop), .b(Bop), .cnt(e_cnt), .flags_in(e_fl), .result(alu_r), .flags_out(alu_f), .fmask(alu_m));

// the slow unit
wire        sl_done, sl_de, sl_dnx;
wire [31:0] sl_lo, sl_hi;
wire [5:0]  sl_fl, sl_fm;
wire        sl_m1 = cls == `C_MUL && e_u[`U_OP] == 5'd1;
wire        sl_go = e_v && e_slw && ~e_sst && rdy && ~e_stl && ~flush;
c3_slow slow(.clk(clk), .rst_n(rst_n), .start(sl_go),
             .kind(cls == `C_MUL ? 2'd1 : cls == `C_DIV ? 2'd2 : 2'd0), .op(e_u[`U_OP]), .sz(sz),
             .a(sl_m1 ? Bop : Aop), .b(sl_m1 ? imm : Bop), .cnt(e_cnt), .fin(e_fl),
             .hi_ld(e_go && cls == `C_DIVH), .hi_in(Aop), .cdh(cls == `C_SLOW && e_u[`U_SX]),
             .done(sl_done), .dnx(sl_dnx), .lo(sl_lo), .hi(sl_hi), .fl(sl_fl), .fm(sl_fm), .de(sl_de));

function cond(input [3:0] cc, input [5:0] f);
    reg c;
    begin
        case(cc[3:1])
        3'd0: c = f[5];
        3'd1: c = f[0];
        3'd2: c = f[3];
        3'd3: c = f[0] | f[3];
        3'd4: c = f[4];
        3'd5: c = f[1];
        3'd6: c = f[4] ^ f[5];
        default: c = (f[4] ^ f[5]) | f[3];
        endcase
        cond = c ^ cc[0];
    end
endfunction
function [31:0] merge(input [31:0] old, input [31:0] v, input [1:0] s, input h);
    merge = s == 2'd2 ? v : s == 2'd1 ? { old[31:16], v[15:0] } : h ? { old[31:16], v[7:0], old[7:0] } : { old[31:8], v[7:0] };
endfunction
`ifdef CPU586
function [31:0] cpuid(input [1:0] r, input [31:0] leaf);       // (CPU586) GenuineIntel, family 5 model 2 stepping C (P54C)
    case(r)
    2'd0:    cpuid = leaf == 32'd0 ? 32'h756E6547 : 32'd0;     // EBX
    2'd1:    cpuid = leaf == 32'd0 ? 32'h6C65746E : 32'd0;     // ECX
    2'd2:    cpuid = leaf == 32'd0 ? 32'h49656E69 : 32'h131;   // EDX (FPU, TSC, MSR, CX8)
    default: cpuid = leaf == 32'd0 ? 32'd1 : 32'h0000052C;     // EAX
    endcase
endfunction
`else
function [31:0] cpuid(input [1:0] r, input [31:0] leaf);       // GenuineIntel, family 4 model 8 (486DX4), as core 2
    case(r)
    2'd0:    cpuid = leaf == 32'd0 ? 32'h756E6547 : 32'd0;     // EBX
    2'd1:    cpuid = leaf == 32'd0 ? 32'h6C65746E : 32'd0;     // ECX
    2'd2:    cpuid = leaf == 32'd0 ? 32'h49656E69 : 32'd1;     // EDX (FPU)
    default: cpuid = leaf == 32'd0 ? 32'd1 : 32'h00000480;     // EAX
    endcase
endfunction
`endif
wire        cc   = cond(e_u[`U_CC], e_fl);
wire [31:0] mvx  = e_u[`U_SSZ] == 2'd0 ? { {24{e_u[`U_SX] & Bop[7]}}, Bop[7:0] } :
                   e_u[`U_SSZ] == 2'd1 ? { {16{e_u[`U_SX] & Bop[15]}}, Bop[15:0] } : Bop;
wire        bsg  = sz == 2'd0 ? Bop[7] : sz == 2'd1 ? Bop[15] : Bop[31];
wire [31:0] efi  = (e_ef & 32'h00247FD5) | 32'h00000002;       // EFLAGS as PUSHF / LAHF see it (VM, RF read as 0)
// (step 3) C_CHK: system operations. Operands A / B (registers), IMM; the result (descriptor / TSS addresses, gate
// fields) and a check: ck_f raises ck_ev = { trap, error code pushed, error code, vector }.
//   0 the vector (IMM) within the IDT limit, real mode (4-byte entries) -> #GP
//   1 ... protected mode (8-byte gates) -> #GP(vec * 8 + 2); INT n in V86 mode with IOPL < 3 -> #GP(0)
//   2 the gate (A = its high dword): type 5 / 6 / 7 / 14 / 15, INT n: DPL >= CPL -> #GP(vec * 8 + 2); P -> #NP(..)
//   3 result A[31:16] (the gate's selector)
//   4 result the gate's offset (A low, B high dword; a 286 gate: 16 bits)
//   5 the code selector A: null -> #GP(0); beyond its table -> #GP(sel); result the descriptor's address
//   6 the code descriptor (A = high dword, B = selector) for an event: code segment, DPL <= CPL -> #GP(sel); P -> #NP(sel)
//     (V86: the target must be a non-conforming DPL 0 one -> #GP(sel))
//   7 result the TSS's stack field for the new CPL (A = the code descriptor's high dword): TSS base + 4 + 8 * DPL;
//     beyond the TSS limit -> #TS(TR)
//   8 the new stack selector A for DPL (B = the code descriptor's high dword): null / RPL != DPL / beyond its table
//     -> #TS(sel); result the descriptor's address
//   9 RET / IRET's code descriptor (A high, B selector): code, RPL >= CPL, DPL = RPL (conforming: <=) -> #GP; P -> #NP
//  10 RET / IRET's new SS selector A for the new CS B: null -> #GP(0), RPL = CS's RPL, in its table -> #GP(sel); address
//  11 a selector A: null -> #GP(0), in its table -> #GP(sel); the descriptor's address
//  13 LLDT / LTR: CPL 0 -> #GP(0); a non-null selector A with TI or beyond the GDT -> #GP(sel); the address
//  25 / 26 a segment register load: the selector / the descriptor; 27 the accessed bit's store; 28 far JMP / CALL's
//     code segment; 29 a call gate; 30 JMP through a call gate: its code segment
//  16 LTR's descriptor; 17 an address (no check); 18 LAR; 19 a limit; 20 LSL 21 VERR 22 VERW (ZF); 23 ZF = 0; 24 ARPL
// C_UBR (result bit 0 = taken): 0 a task gate (A = the gate's high dword), 1 a 32-bit gate, 2 to an inner level
// (A = the code descriptor's high dword: non-conforming, DPL < CPL; or from V86 mode), 3 V86 mode, 7 never (a barrier),
// 14 a descriptor's B bit set (A = its high dword: the new SS of an outer return is 32-bit); (13: a task switch's checkpoint, c3_commit)
wire [1:0]  a_dpl  = A[14:13];
wire [15:0] a_sel  = A[15:0];
wire [31:0] s_tb   = a_sel[2] ? ldt_base : gdtr_base;
wire [15:0] s_tl   = a_sel[2] ? ldt_limit : gdtr_limit;
wire        s_out  = { a_sel[15:3], 3'b111 } > s_tl;
wire [31:0] s_da   = s_tb + { 16'd0, a_sel[15:3], 3'b000 };
wire [15:0] vec8   = { 5'd0, imm[7:0], 3'b010 };
wire [3:0]  gty    = A[11:8];
wire        vm     = e_ef[17];
wire [31:0] tss_o  = { 27'd0, B[14:13], 3'b100 };
reg         ck_f, ck_z;
reg  [25:0] ck_ev;
// LAR / LSL / VERR / VERW (A = the descriptor's high dword, B = the selector): accessible at CPL / RPL?
wire [1:0]  b_rpl  = B[1:0];
wire        dpl_ok = ~(a_dpl < cpl || a_dpl < b_rpl);
wire        lar_ok = A[12] ? ((A[11] && A[10]) || dpl_ok) :
                     ((gty == 4'd1 || gty == 4'd2 || gty == 4'd3 || gty == 4'd4 || gty == 4'd5 || gty == 4'd9 ||
                       gty == 4'd11 || gty == 4'd12) && dpl_ok);
wire        lsl_ok = A[12] ? ((A[11] && A[10]) || dpl_ok) :
                     ((gty == 4'd1 || gty == 4'd2 || gty == 4'd3 || gty == 4'd9 || gty == 4'd11) && dpl_ok);
wire        vrr_ok = A[12] && (A[11] ? (A[9] && (A[10] || dpl_ok)) : dpl_ok);
wire        vrw_ok = A[12] && ~A[11] && A[9] && dpl_ok;
wire [31:0] lim20  = { 12'd0, B[19:16], A[15:0] };
// a data segment register load's descriptor checks (QEMU helper_load_seg; A high dword, B selector, SR the register)
wire        sg_g   = ~A[12] || (e_u[`U_SR] == 3'd2 ? (A[11] || ~A[9] || b_rpl != cpl || a_dpl != cpl) :
                                 ((A[11] && ~A[9]) || ((~A[11] || ~A[10]) && (a_dpl < cpl || a_dpl < b_rpl))));
reg  [31:0] ck_r;
// (step 3) the adder results (descriptor address, TSS stack address, I/O map offset) are AND-ORed in with selects
// registered at M -> E (k_*), after the case: the case's mux tree stays off the carry chains' ends
reg         k_da, k_ts, k_io, rsu_d;
wire [31:0] ck_rx;
wire        ts_bad = A[12] || (imm[1:0] == 2'd2 ? (gty != 4'd3 && gty != 4'd11) : (gty != 4'd1 && gty != 4'd9)) ||
                     (imm[1:0] == 2'd1 && (a_dpl < cpl || a_dpl < b_rpl));
wire [31:0] io_o   = { 16'd0, A[15:0] } + { 19'd0, B[15:3] };
// (step 4 timing: the limit compare in the same add - one carry chain: A + B/8 - limit, its sign)
wire [17:0] io_d   = { 2'd0, A[15:0] } + { 5'd0, B[15:3] } + { 2'b11, ~tr_limit } + 18'd1;
function [25:0] exv(input [7:0] v, input [15:0] e); exv = { 2'b01, e, v }; endfunction
always @(*) begin
    ck_f = 1'b0; ck_ev = 26'd13; ck_r = 32'd0; ck_z = 1'b0;
    if(cls == `C_UBR) case(e_u[`U_OP])
        5'd0: ck_r[0] = gty == 4'd5;
        5'd1: ck_r[0] = A[11];
        5'd2: ck_r[0] = vm || (~A[10] && a_dpl < cpl);
        5'd3: ck_r[0] = vm;
        5'd4: ck_r[0] = B[1:0] > cpl;                   // RET / IRET: to an outer level (B = the new CS)
        5'd5: ck_r[0] = e_ef[14];                       // NT: IRET returns from a nested task
        5'd6: ck_r[0] = A[17];                          // IRETD's EFLAGS (A): to V86 mode
        5'd8: ck_r[0] = a_sel[15:2] == 14'd0 || s_out;  // a null selector or one beyond its table
        5'd9: ck_r[0] = ~A[12];                         // a system descriptor (A high dword)
        5'd10: ck_r[0] = gty == 4'd1 || gty == 4'd9 || gty == 4'd5;     // a TSS or a task gate
        5'd11: ck_r[0] = A[4:0] == 5'd0;                // a count (A) is 0
        5'd12: ck_r[0] = 1'b1;                          // always (a microcode jump)
        5'd14: ck_r[0] = A[22];                         // (stallw) a descriptor's B bit (A high dword): a 32-bit SS
        default: ;
    endcase
    else case(e_u[`U_OP])
    5'd0: ck_f = { 6'd0, imm[7:0], 2'b11 } > idtr_limit;
    5'd1: begin
        ck_f = (ev_intn && vm && e_ef[13:12] != 2'd3) || { 5'd0, imm[7:0], 3'b111 } > idtr_limit;
        ck_ev = (ev_intn && vm && e_ef[13:12] != 2'd3) ? exv(8'd13, 16'd0) : exv(8'd13, vec8);
    end
    5'd2: begin
        ck_f  = ~(gty == 4'd5 || gty == 4'd6 || gty == 4'd7 || gty == 4'd14 || gty == 4'd15) || A[12] ||
                (ev_soft && a_dpl < cpl) || ~A[15];
        ck_ev = (~(gty == 4'd5 || gty == 4'd6 || gty == 4'd7 || gty == 4'd14 || gty == 4'd15) || A[12] ||
                (ev_soft && a_dpl < cpl)) ? exv(8'd13, vec8) : exv(8'd11, vec8);
    end
    5'd3: ck_r = { 16'd0, A[31:16] };
    5'd4: ck_r = B[11] ? { B[31:16], A[15:0] } : { 16'd0, A[15:0] };
    5'd5: begin
        ck_f = a_sel[15:2] == 14'd0 || s_out;
        ck_ev = a_sel[15:2] == 14'd0 ? exv(8'd13, 16'd0) : exv(8'd13, { a_sel[15:2], 2'b00 });
    end
    5'd6: begin
        ck_f  = ~A[12] || ~A[11] || a_dpl > cpl || (vm && (A[10] || a_dpl != 2'd0)) || ~A[15];
        ck_ev = (~A[12] || ~A[11] || a_dpl > cpl || (vm && (A[10] || a_dpl != 2'd0))) ? exv(8'd13, { B[15:2], 2'b00 }) :
                exv(8'd11, { B[15:2], 2'b00 });
    end
    5'd7: begin
        ck_f = ~tr32 || { 16'd0, tr_limit } < tss_o + 32'd7;
        ck_ev = exv(8'd10, { tr_sel[15:2], 2'b00 });
    end
    5'd8: begin
        ck_f = a_sel[15:2] == 14'd0 || a_sel[1:0] != B[14:13] || s_out;
        ck_ev = exv(8'd10, { a_sel[15:2], 2'b00 });
    end
    5'd9: begin                                         // RET / IRET's code descriptor (A high dword, B the selector)
        ck_f  = ~A[12] || ~A[11] || B[1:0] < cpl || (A[10] ? a_dpl > B[1:0] : a_dpl != B[1:0]) || ~A[15];
        ck_ev = (~A[12] || ~A[11] || B[1:0] < cpl || (A[10] ? a_dpl > B[1:0] : a_dpl != B[1:0])) ? exv(8'd13, { B[15:2], 2'b00 }) :
                exv(8'd11, { B[15:2], 2'b00 });
    end
    5'd10: begin                                        // RET / IRET's new SS (A) for the new CS (B): -> #GP
        ck_f  = a_sel[15:2] == 14'd0 || a_sel[1:0] != B[1:0] || s_out;
        ck_ev = exv(8'd13, a_sel[15:2] == 14'd0 ? 16'd0 : { a_sel[15:2], 2'b00 });
    end
    5'd11: begin                                        // a selector A (null: #GP(0)) within its table, -> #GP(sel); the address
        ck_f  = a_sel[15:2] == 14'd0 || s_out;
        ck_ev = exv(8'd13, a_sel[15:2] == 14'd0 ? 16'd0 : { a_sel[15:2], 2'b00 });
    end
    5'd25: begin                                        // a segment load (SR): null -> SS #GP(0); beyond the table -> #GP(sel)
        ck_f  = a_sel[15:2] == 14'd0 ? e_u[`U_SR] == 3'd2 : s_out;
        ck_ev = exv(8'd13, a_sel[15:2] == 14'd0 ? 16'd0 : { a_sel[15:2], 2'b00 });
    end
    5'd26: begin                                        // ... its descriptor (A high, B selector)
        ck_f  = sg_g || ~A[15];
        ck_ev = exv(sg_g ? 8'd13 : e_u[`U_SR] == 3'd2 ? 8'd12 : 8'd11, { B[15:2], 2'b00 });
    end
    5'd27: ck_r = A | 32'h00000100;                     // the accessed bit (stored only if it was clear: x_nost)
    5'd28: begin                                        // far JMP / CALL to a code segment (A high, B selector)
        ck_f  = ~A[11] || (A[10] ? a_dpl > cpl : (b_rpl > cpl || a_dpl != cpl)) || ~A[15];
        ck_ev = exv((~A[11] || (A[10] ? a_dpl > cpl : (b_rpl > cpl || a_dpl != cpl))) ? 8'd13 : 8'd11, { B[15:2], 2'b00 });
    end
    5'd29: begin                                        // a call gate (A high, B selector): DPL >= CPL, RPL -> #GP; P -> #NP
        ck_f  = (gty != 4'd4 && gty != 4'd12) || a_dpl < cpl || a_dpl < b_rpl || ~A[15];
        ck_ev = exv(((gty != 4'd4 && gty != 4'd12) || a_dpl < cpl || a_dpl < b_rpl) ? 8'd13 : 8'd11, { B[15:2], 2'b00 });
    end
    5'd30: begin                                        // JMP through a call gate: the code segment (A high, B selector)
        ck_f  = ~A[12] || ~A[11] || (A[10] ? a_dpl > cpl : a_dpl != cpl) || ~A[15];
        ck_ev = exv(8'd13, { B[15:2], 2'b00 });
    end
    5'd31: case(imm[1:0])                               // I/O permission (IMM: the step):
        2'd2: begin ck_r = tr_base + 32'h66; ck_f = ~tr32 || tr_limit < 16'h67; ck_ev = exv(8'd13, 16'd0); end  // the map's base
        2'd0: begin                                     // A the map's offset, B the port: the bitmap word's offset in the TSS
            ck_f = ~io_d[17]; ck_ev = exv(8'd13, 16'd0);     // io_o >= TR limit (+ TR base: microcode)
        end
        default: begin ck_f = |(A[15:0] >> B[2:0] & (sz == 2'd0 ? 16'd1 : sz == 2'd1 ? 16'd3 : 16'd15)); ck_ev = exv(8'd13, 16'd0); end
        endcase
    5'd13: begin                                        // LLDT: CPL 0; the selector A: TI -> #GP(sel), beyond the GDT -> #GP(sel)
        ck_f  = cpl != 2'd0 || (a_sel[15:2] != 14'd0 && (a_sel[2] || s_out));
        ck_ev = exv(8'd13, cpl != 2'd0 ? 16'd0 : { a_sel[15:2], 2'b00 });
    end
    5'd16: begin                                        // LTR's descriptor (A high, B selector): available TSS -> #GP; P -> #NP
        ck_f  = ts_bad || ~A[15];                       // (IMM 1: a far JMP / CALL's, DPL too; 2: IRET's, busy -> #TS;
        ck_ev = exv(ts_bad ? (imm[1] ? 8'd10 : 8'd13) : 8'd11, { B[15:2], 2'b00 });     //  3: through a gate)
    end
    5'd17: ;                                            // a descriptor's address (no check: k_da)
    5'd18: begin ck_z = lar_ok; ck_r = A & 32'h00FFFF00; end                         // LAR: limit 19:16 too (a 486, core 2; QEMU masks them)
    5'd19: ck_r = B[23] ? { lim20[19:0], 12'hFFF } : lim20;                           // the limit (A low, B high)
    5'd20: ck_z = lsl_ok;                                                             // LSL
    5'd21: ck_z = vrr_ok;                                                             // VERR
    5'd22: ck_z = vrw_ok;                                                             // VERW
    5'd23: ck_z = 1'b0;                                                               // (a bad selector)
    5'd24: begin ck_z = A[1:0] < B[1:0]; ck_r = A[1:0] < B[1:0] ? { A[31:2], B[1:0] } : A; end   // ARPL
`ifdef CPU586
    5'd12: begin ck_f = cpl != 2'd0 || A != 32'h10; ck_ev = exv(8'd13, 16'd0); end    // (CPU586) RDMSR / WRMSR: MSR 10h, CPL 0
    5'd14: begin ck_f = cr4_tsd && cpl != 2'd0; ck_ev = exv(8'd13, 16'd0); end         // (CPU586) RDTSC: CR4.TSD
    5'd15: ck_z = ~|(A | B);                                                             // (CPU586) CMPXCHG8B: ZF
`endif
    default: ;
    endcase
end
// (step 3) MOVSR OP 1 (an event's new SS): the loaded descriptor (e_data) must be a present writable data segment of
// DPL = the selector's RPL (B) -> #TS(sel)
wire [31:0] dh     = e_data[63:32];
reg         k_ms, k_chk, k_div, k_bnd, k_ud, k_cr, k_fj;  // (merge timing) cls == C_MOVSR / C_CHK / C_DIV / C_BOUND / C_UD / C_MOVCR / C_FARJ
`ifdef CPU586
// (CPU586) MOV CR4, r32 (C_MOVCR OP 0 SR 4, its class flag registered as k_cr): a 1 in any bit but TSD (2) -> #GP(0)
reg         k_cr4;
wire        cr4_f  = k_cr4 && |(Bop & ~32'h4);
always @(posedge clk) if(m_go) k_cr4 <= m_u[`U_CLS] == `C_MOVCR && m_u[`U_OP] == 5'd0 && m_u[`U_SR] == 3'd4;
`endif
wire        sr_f   = k_ms && e_u[`U_OP] == 5'd1 && (~dh[12] || dh[11] || ~dh[9] || dh[14:13] != B[1:0] || ~dh[15]);
// (step 3) MOVSR OP 3 (IRET / RETF to an outer level: the new SS): writable data, DPL = RPL -> #GP(sel); P -> #NP(sel)
wire        sr3_g  = ~dh[12] || dh[11] || ~dh[9] || dh[14:13] != B[1:0];
wire        sr3_f  = k_ms && e_u[`U_OP] == 5'd3 && (sr3_g || ~dh[15]);
// (step 3) MOVSR OP 5 (a call gate's new SS): as OP 1, but not present -> #SS(sel)
wire        sr5_g  = ~dh[12] || dh[11] || ~dh[9] || dh[14:13] != B[1:0];
wire        sr5_f  = k_ms && e_u[`U_OP] == 5'd5 && (sr5_g || ~dh[15]);
// (step 3) FARJ OP 6 (far JMP / CALL to a code segment): the target within its limit -> #GP(0)
wire [31:0] dlim   = dh[23] ? { dh[19:16], e_data[15:0], 12'hFFF } : { 12'd0, dh[19:16], e_data[15:0] };
wire        fj6_f  = k_fj && e_u[`U_OP] == 5'd6 && x_tgt > dlim;
assign x_nost  = cls == `C_CHK && e_u[`U_OP] == 5'd27 && A[8];
// (step 3) IOPL-sensitive instructions -> #GP(0): CLI / STI (protected mode, CPL > IOPL; V86: IOPL < 3); PUSHF / POPF
// (and IRET: its WRFL) in V86 mode with IOPL < 3
wire        iopl3  = e_ef[13:12] == 2'd3;
wire        prv_f  = e_u[`U_PRV] && cpl != 2'd0;
// (step 3) MOVCR OP 4 (LLDT): an LDT descriptor (system type 2) -> #GP(sel); present -> #NP(sel)
wire        ll_g   = dh[12] || dh[11:8] != 4'd2;
wire        ll_f   = k_cr && e_u[`U_OP] == 5'd4 && (ll_g || ~dh[15]);
wire        sens_f = (cls == `C_FLAG && (e_u[`U_OP] == `F_CLI || e_u[`U_OP] == `F_STI) && e_u[`U_PM] && cpl > e_ef[13:12]) ||
                     (cls == `C_RDFL && e_u[`U_OP] == 5'd0 && e_u[`U_MEM] == `M_ST && vm && ~iopl3) ||
                     (cls == `C_WRFL && (e_u[`U_OP] == 5'd1 || e_u[`U_OP] == 5'd2) && vm && ~iopl3);
assign ck_rx = ck_r | ({32{k_da}} & s_da) | ({32{k_ts}} & (tr_base + tss_o)) | ({32{k_io}} & io_o);
reg  [31:0] oth;
always @(*) case(e_rsel)
    R_B:     oth = Bop;
    R_MOVX:  oth = mvx;
    R_SLO:   oth = sl_lo;
    R_SHI:   oth = sl_hi;
    R_LIN:   oth = e_u[`U_A16] ? { 16'd0, e_lin[15:0] } : e_lin;       // (LEA)
    R_CC:    oth = { 31'd0, cc };
    R_FL:    oth = e_u[`U_RDH] ? { 24'd0, efi[7:0] } : e_u[`U_OP] == 5'd1 ? ((e_ef & 32'h00277FD5) | 32'h2) :
                   e_u[`U_OP] == 5'd2 ? ((e_ef & 32'h00273FD5) | 32'h2) : efi;      // (OP 2: a task switch's IRET: NT clear)   // (OP 1: an event's image, VM RF too)
    R_SIGN:  oth = {32{bsg}};
    R_CMOV:  oth = cc ? Bop : Aop;
    R_CPUID: oth = cpuid(e_u[`U_OP], A);
    R_SALC:  oth = e_fl[0] ? 32'hFF : 32'd0;
    R_SYS:   oth = ck_rx;
    default: oth = e_u[`U_NXT];
endcase
wire [31:0] res = e_ralu ? alu_r : oth;

// flags
reg  [31:0] ef, wfm;
reg  [5:0]  f6;
always @(*) begin
    f6 = e_fl;
    case(cls)
    `C_SLOW, `C_MUL, `C_DIV: if(e_u[`U_FW]) f6 = (e_u[`U_CLS] == `C_SLOW && e_u[`U_OP] >= `A_BT && e_u[`U_OP] <= 5'd28) ?
                                                  { e_fl[5:1], sl_fl[0] } : (sl_fl & sl_fm) | (e_fl & ~sl_fm);
    default: ;
    endcase
    ef = e_ef;
    { ef[11], ef[7], ef[6], ef[4], ef[2], ef[0] } = f6;
    if(cls == `C_FLAG) case(e_u[`U_OP])
        `F_CLC: ef[0] = 1'b0;
        `F_STC: ef[0] = 1'b1;
        `F_CMC: ef[0] = ~e_ef[0];
        `F_CLD: ef[10] = 1'b0;
        `F_STD: ef[10] = 1'b1;
        `F_CLI: ef[9] = 1'b0;
        `F_STI: ef[9] = 1'b1;
        `F_EVF: begin ef[8] = 1'b0; ef[14] = 1'b0; ef[17] = 1'b0; ef[16] = 1'b0; if(~Aop[8]) ef[9] = 1'b0; end
        default: begin ef[9] = 1'b0; ef[8] = 1'b0; ef[18] = 1'b0; end      // F_INT
        endcase
    if(cls == `C_CHK && e_u[`U_FW]) ef[6] = ck_z;                       // (step 3: LAR LSL VERR VERW ARPL)
    if(cls == `C_WRFL) begin
        case(e_u[`U_OP])
        5'd0:    wfm = 32'h000000D5;            // SAHF
        5'd1:    wfm = 32'h00007FD5;            // POPF / IRET 16
        5'd2:    wfm = 32'h00247FD5;            // POPFD (not VM, RF)
        5'd4:    wfm = 32'h00007FD5;            // (step 3) IRET, protected mode, 16
        5'd5:    wfm = 32'h00257FD5;            // (step 3) ... 32 (RF too)
        default: wfm = 32'h00277FD5;            // (step 3) IRETD to V86 mode (CPL 0), 7 a task switch: everything
        endcase
        // (step 3) in protected mode: IOPL only at CPL 0, IF only at CPL <= IOPL (V86: CPL 3)
        if(e_u[`U_PM] && e_u[`U_OP] < 5'd6 && cpl != 2'd0) wfm[13:12] = 2'b00;
        if(e_u[`U_PM] && e_u[`U_OP] < 5'd6 && cpl > e_ef[13:12]) wfm[9] = 1'b0;
        ef = (e_ef & ~wfm) | (Bop & wfm);
        if(e_u[`U_OP] == 5'd2) ef[16] = 1'b0;
    end
    ef[1] = 1'b1;
    // (step 4) the fast ALU's flags go in last, by a select registered at M -> E (e_fa: C_ALU writing flags; no other
    // case above touches OSZAPC then): its ZF / PF stay off the class mux
    if(e_fa) { ef[11], ef[7], ef[6], ef[4], ef[2], ef[0] } = alu_f;
end

// counts, loops, exits
wire        cz  = e_u[`U_C16] ? A[15:0] == 16'd0 : A == 32'd0;
wire        c1  = e_u[`U_C16] ? A[15:0] == 16'd1 : A == 32'd1;
reg         xt;
always @(*) case(e_u[`U_XC])
    `X_ZERO:   xt = cz;
    `X_CNT:    xt = c1;
    `X_CNTE:   xt = c1 || ~e_fl[3];
    `X_CNTNE:  xt = c1 || e_fl[3];
    `X_LOOP:   xt = ~c1;
    `X_LOOPE:  xt = ~c1 && e_fl[3];
    `X_LOOPNE: xt = ~c1 && ~e_fl[3];
    default:   xt = 1'b0;
endcase
// BOUND: OP 0 A < B (the lower bound), OP 1 A > B (the upper bound), signed
wire signed [32:0] bA = sz == 2'd1 ? { {17{Aop[15]}}, Aop[15:0] } : { Aop[31], Aop };
wire signed [32:0] bB = sz == 2'd1 ? { {17{Bop[15]}}, Bop[15:0] } : { Bop[31], Bop };
wire        bout = e_u[`U_OP] == 5'd0 ? bA < bB : bA > bB;

assign x_res   = merge(A, res, e_wsz, e_u[`U_RDH]);
assign x_sd    = e_u[`U_SDB] ? Bop : res;
assign x_fl    = ef;
assign x_taken = cls == `C_JCC ? cc : (cls == `C_LOOP || cls == `C_STR) ? xt : (cls == `C_JMP || cls == `C_CALL || cls == `C_RET);
wire [31:0] tind = cls == `C_RET ? ld : (cls == `C_FARJ ? A : Bop);
wire        trel = ((cls == `C_JMP || cls == `C_CALL || cls == `C_FARJ) && e_u[`U_OP] == 5'd0) || (cls == `C_FARJ && e_u[`U_OP] == 5'd7) ||
                   cls == `C_JCC || cls == `C_LOOP;
assign x_tgt   = cls == `C_STR ? e_u[`U_NXT] : trel ? e_u[`U_TGT] : e_u[`U_T16] ? { 16'd0, tind[15:0] } : tind;
// (step 4) branch prediction check: the front end went on at PTG after a PT micro-op, else at NXT. A table jump
// redirects when where it goes (taken: TGT / the indirect target; else NXT) is not where the front end went; any other
// micro-op with PT (a mark on a non-jump) redirects to NXT; the rest keep the old rule (taken -> restart at the target)
wire        e_pt   = e_u[`U_PT];
wire        eq_t   = x_tgt == e_pnx;
assign x_rd    = (e_pc || e_pt) ? (x_taken ? ~eq_t : (e_pt && ~e_eqn)) : x_taken;
assign x_rdt   = x_taken ? x_tgt : e_u[`U_NXT];
assign x_x     = cls == `C_OUT ? Aop : cls == `C_IN ? A : cls == `C_MOVCR ? Bop : B;   // (MOVCR: Bop - LMSW m16 carries its loaded value there)
// (cyc) history (in order: E is where the jumps resolve; a restart from here or W takes F and D2 back to it)
wire [31:0] e_nx   = e_u[`U_NXT];
wire [3:0]  gh_end = e_nx[3:0] - 4'd1;
always @(posedge clk or negedge rst_n)
    if(!rst_n) begin gh_e <= 6'd0; ph_v <= 1'b0; end
    else begin
        if(e_go && e_pc && x_taken) gh_e <= { gh_e[3:0], gh_end[1:0] ^ gh_end[3:2] };
        ph_v <= e_go && e_pc && (cls == `C_JCC || cls == `C_LOOP);
    end
always @(posedge clk) begin ph_tk <= x_taken; ph_nx <= e_nx[9:0]; ph_gh <= gh_e; end
assign x_y     = (cls == `C_FARJ && (e_u[`U_OP] == 5'd0 || e_u[`U_OP] == 5'd7)) ? imm[15:0] :
                 (((cls == `C_OUT || cls == `C_IN) && e_u[`U_OP] == 5'd0) || (cls == `C_MOVSR && bi)) ? imm[15:0] : B[15:0];
assign x_ld    = e_data;
`ifdef CPU586
assign x_exc   = (cls == `C_CHK && ck_f) || sr_f || sr3_f || sr5_f || fj6_f || sens_f || prv_f || cr4_f || ll_f || (cls == `C_DIV && sl_de) || (cls == `C_BOUND && bout) || cls == `C_EXC || (cls == `C_UD && e_u[`U_OP] == 5'd0);
assign x_ev    = (sens_f || prv_f || cr4_f) ? exv(8'd13, 16'd0) : k_chk ? ck_ev :
`else
assign x_exc   = (cls == `C_CHK && ck_f) || sr_f || sr3_f || sr5_f || fj6_f || sens_f || prv_f || ll_f || (cls == `C_DIV && sl_de) || (cls == `C_BOUND && bout) || cls == `C_EXC || (cls == `C_UD && e_u[`U_OP] == 5'd0);
// C_EXC's IMM: { error code[15:0], 6'd0, error code pushed, trap, vector[7:0] }
assign x_ev    = (sens_f || prv_f) ? exv(8'd13, 16'd0) : k_chk ? ck_ev :
`endif
                 ll_f ? exv(ll_g ? 8'd13 : 8'd11, { B[15:2], 2'b00 }) :
                 fj6_f ? exv(8'd13, 16'd0) :
                 sr5_f ? exv(sr5_g ? 8'd10 : 8'd12, { B[15:2], 2'b00 }) :
                 k_ms ? exv(e_u[`U_OP] == 5'd1 ? 8'd10 : sr3_g ? 8'd13 : 8'd11, { B[15:2], 2'b00 }) : k_div ? 26'd0 : k_bnd ? 26'd5 : k_ud ? 26'd6 : { imm[8], imm[9], imm[31:16], imm[7:0] };

// the next cycle's bypass selects: which register will W hold next? E's micro-op if it fires now, else W's own
wire        nv   = e_go ? 1'b1 : s_w[`S_V];
wire        nwr  = e_go ? e_u[`U_WR] : s_w[`S_WR];
wire [3:0]  nrd  = e_go ? e_u[`U_RD] : s_w[`S_RD];
wire        nsp  = e_go ? e_u[`U_SPW] : s_w[`S_SPW];
wire [3:0]  nspr = e_go ? e_u[`U_SPR] : s_w[`S_SPR];
wire        n_bar = nv && nwr && nrd == m_u[`U_RA];
wire        n_bas = ~n_bar && nv && nsp && nspr == m_u[`U_RA];
wire        n_bbr = nv && nwr && nrd == m_u[`U_RB];
wire        n_bbs = ~n_bbr && nv && nsp && nspr == m_u[`U_RB];
// ... the same for E's own micro-op while it holds (W's micro-op does not change then)
wire        h_bar = s_w[`S_V] && s_w[`S_WR] && s_w[`S_RD] == e_u[`U_RA];
wire        h_bas = ~h_bar && s_w[`S_V] && s_w[`S_SPW] && s_w[`S_SPR] == e_u[`U_RA];
wire        h_bbr = s_w[`S_V] && s_w[`S_WR] && s_w[`S_RD] == e_u[`U_RB];
wire        h_bbs = ~h_bbr && s_w[`S_V] && s_w[`S_SPW] && s_w[`S_SPR] == e_u[`U_RB];
wire        n_bm  = m_u[`U_BSEL] == `B_MEM;
wire        n_bi  = m_u[`U_BSEL] == `B_IMM;
wire [31:0] n_imm = m_u[`U_IMM];
wire [5:0]  n_cls = m_u[`U_CLS];
wire        bm    = e_u[`U_BSEL] == `B_MEM;
wire        bi    = e_u[`U_BSEL] == `B_IMM;
// (cyc: me_ff - the memory operand is W's result - meets the forwarding selects in a term of registers only)
wire        n_amf = m_u[`U_AMEM] && ~me_ff, n_bmf = n_bm && ~me_ff;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        e_v <= 1'b0; e_pend <= 1'b0; e_have <= 1'b0; e_use <= 1'b0; e_sst <= 1'b0; e_sdn <= 1'b0; e_fws <= 1'b0; e_ffw <= 1'b0; e_swt <= 1'b0;
        e_ef <= 32'h00000002; e_bar <= 1'b0; e_bas <= 1'b0; e_bbr <= 1'b0; e_bbs <= 1'b0; e_stl <= 1'b0;
    end
    else begin
        rsu_d <= rsu_now;                   // (registered: nothing reaches E until the restart's micro-ops do)
        if(undo) e_ef <= ef_ck; else if(rsu_d) e_ef <= ef_cm; else if(e_go) e_ef <= ef;
        if(flush) begin e_v <= 1'b0; e_pend <= 1'b0; e_have <= 1'b0; e_sst <= 1'b0; e_sdn <= 1'b0; e_stl <= 1'b0; e_fws <= 1'b0; e_ffw <= 1'b0; e_swt <= 1'b0; end
        else if(m_go) begin
            e_v <= 1'b1; e_pend <= me_pend; e_use <= me_use; e_have <= me_have || me_ff; e_sst <= 1'b0; e_sdn <= 1'b0;
            e_swt <= n_cls == `C_SLOW || n_cls == `C_MUL || n_cls == `C_DIV;
            e_fws <= me_fe && ~me_ff; e_ffw <= me_ff; e_fsh <= me_fsh;
            e_bar <= n_bar; e_bas <= n_bas; e_bbr <= n_bbr; e_bbs <= n_bbs;
            e_as  <= { n_amf || (~m_u[`U_AMEM] && ~m_u[`U_RAH] && n_bas), m_u[`U_AMEM] || (~m_u[`U_RAH] && n_bar) };
            e_bs  <= { n_bmf || (~n_bm && ~n_bi && ~m_u[`U_RBH] && n_bbs), n_bm || (~n_bi && ~m_u[`U_RBH] && n_bbr) };
            e_stl <= (~m_u[`U_AMEM] && m_u[`U_RAH] && (n_bar || n_bas)) ||
                     (~n_bm && ~n_bi && m_u[`U_RBH] && (n_bbr || n_bbs)) || (m_u[`U_CCL] && (n_bbr || n_bbs));
        end
        else begin
            if(e_go) e_v <= 1'b0;
            e_bar <= h_bar; e_bas <= h_bas; e_bbr <= h_bbr; e_bbs <= h_bbs;
            e_as  <= e_u[`U_AMEM] ? 2'd3 : (e_u[`U_RAH] || ~(h_bar || h_bas)) ? 2'd0 : h_bar ? 2'd1 : 2'd2;
            e_bs  <= bm ? 2'd3 : (bi || e_u[`U_RBH] || ~(h_bbr || h_bbs)) ? 2'd0 : h_bbr ? 2'd1 : 2'd2;
            e_stl <= (~e_u[`U_AMEM] && e_u[`U_RAH] && (h_bar || h_bas)) ||
                     (~bm && ~bi && e_u[`U_RBH] && (h_bbr || h_bbs)) || (e_u[`U_CCL] && (h_bbr || h_bbs));
            if(mp_ld_done && e_v && e_pend) begin e_pend <= 1'b0; if(e_use) e_have <= 1'b1; end
            if(e_fws) begin e_fws <= 1'b0; e_have <= 1'b1; end
            e_ffw <= 1'b0;
            if(sl_go) e_sst <= 1'b1;
            if(sl_done && e_sst) e_sdn <= 1'b1;
            if(sl_dnx && e_sst) e_swt <= 1'b0;
        end
    end
end
always @(posedge clk) begin
    if(m_go) begin
        e_slow <= me_slow;                                          // (step 3 paging)
        e_u <= m_u; e_lin <= m_lin; e_res <= m_res; e_rok <= m_rok; e_spv <= m_spv; e_sc <= m_sc;
        e_va <= me_va; e_vb <= me_vb; e_data <= me_data;
        e_ao  <= m_u[`U_RAH] ? { 24'd0, me_va[15:8] } : me_va;
        e_bo  <= n_bi ? n_imm : m_u[`U_RBH] ? { 24'd0, me_vb[15:8] } : me_vb;
        e_cnt <= m_u[`U_CCL] ? me_vb[4:0] : n_imm[4:0];
        e_ralu <= n_cls == `C_ALU || n_cls == `C_LOOP || n_cls == `C_STR;
        // (merge timing) class flags of the fault checks, registered: x_ev -> W's w_ev was 13 levels
        k_ms <= n_cls == `C_MOVSR; k_chk <= n_cls == `C_CHK; k_div <= n_cls == `C_DIV; k_bnd <= n_cls == `C_BOUND;
        k_ud <= n_cls == `C_UD; k_cr <= n_cls == `C_MOVCR; k_fj <= n_cls == `C_FARJ;
        e_slw  <= n_cls == `C_SLOW || n_cls == `C_MUL || n_cls == `C_DIV;
        e_fa   <= n_cls == `C_ALU && m_u[`U_FW];
        e_pc   <= (~m_u[`U_MC] || n_cls == `C_CALL) && (n_cls == `C_JCC || n_cls == `C_JMP || n_cls == `C_CALL || n_cls == `C_RET || n_cls == `C_LOOP);
        e_eqn  <= ~m_u[`U_PJ] && m_u[`U_PTG] == m_u[`U_NXT];
        e_pnx  <= ~m_u[`U_PT] ? m_u[`U_NXT] : m_u[`U_PJ] ? m_u[`U_TGT] : m_u[`U_PTG];     // (cyc: PJ, D2's redirect)
        e_wsz  <= (n_cls == `C_MUL || n_cls == `C_DIV) ? m_u[`U_SSZ] : m_u[`U_SZ];
        k_da  <= n_cls == `C_CHK && (m_u[`U_OP] == 5'd5 || m_u[`U_OP] == 5'd8 || m_u[`U_OP] == 5'd10 || m_u[`U_OP] == 5'd11 ||
                                     m_u[`U_OP] == 5'd13 || m_u[`U_OP] == 5'd17 || m_u[`U_OP] == 5'd25);
        k_ts  <= n_cls == `C_CHK && m_u[`U_OP] == 5'd7;
        k_io  <= n_cls == `C_CHK && m_u[`U_OP] == 5'd31 && n_imm[1:0] == 2'd0;
        e_rsel <= n_cls == `C_MOV ? R_B : n_cls == `C_MOVX ? R_MOVX : (n_cls == `C_MUL || n_cls == `C_DIV || n_cls == `C_SLOW) ? R_SLO :
                  n_cls == `C_HI ? R_SHI : n_cls == `C_LEA ? R_LIN : n_cls == `C_SETCC ? R_CC : n_cls == `C_RDFL ? R_FL :
                  n_cls == `C_SIGN ? R_SIGN : n_cls == `C_CMOV ? R_CMOV : n_cls == `C_CPUID ? R_CPUID : n_cls == `C_SALC ? R_SALC :
                  (n_cls == `C_CHK || n_cls == `C_UBR) ? R_SYS : R_NXT;
    end
    else begin
        e_va <= A; e_vb <= B;
        e_ao  <= e_u[`U_RAH] ? { 24'd0, A[15:8] } : A;
        e_bo  <= bi ? imm : e_u[`U_RBH] ? { 24'd0, B[15:8] } : B;
        e_cnt <= e_u[`U_CCL] ? B[4:0] : imm[4:0];
        if(e_pend && e_use) e_data <= mp_ld_data;                  // (sys100 P1: every cycle until it comes)
        if(e_fws || e_ffw) e_data <= { 32'd0, w_sd >> { e_fsh, 3'b000 } };
        if(mp_ld_done && e_v && e_pend) e_slow <= mp_ld_slow;      // (step 3 paging)
    end
end
wire _unused = &{ 1'b0, alu_m, e_use, sl_hi[0], 1'b0 };
endmodule
