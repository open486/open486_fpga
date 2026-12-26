// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_fpu: core 3's x87 interface (build step 5, docs/CORE3_BUILD.md "Step 5"; docs/CORE3_PIPELINE.md section 10b).
//
// The FPU (hw/rtl/fpu/fpu.v, unchanged except for a `control` output) runs in its own clock domain (clk_fpu). Between
// the two domains:
//   CF  command FIFO, CPU -> FPU, 32 x 128 bits (LUT RAM, written in clk, read in clk_fpu): START (opcode, operand
//       size, mode, instruction / operand pointer, optionally the first load piece), DATA (a load piece), ABORT (undo
//       the last instruction: a store piece faulted after the FPU ran it).
//   RF  result FIFO, FPU -> CPU, 32 x 34 bits: PIECE (a store piece), SKIP (a suppressed store piece: write nothing),
//       AX (FNSTSW AX), MARK (an ABORT was done: everything before it is dropped).
//   pointers cross as Gray codes through two flip-flops; the FPU's state for the CPU ({instructions done, ES, all
//   exceptions masked}) crosses as a snapshot register with a toggle handshake (req / ack, two flip-flops each way).
// The CPU writes CF at W only, in program order. Entries of an instruction become visible to the FPU (the commit
// pointer `cp`, the one that crosses) when its last micro-op commits - so a fault or a restart on one of its load
// pieces drops them (`wp` back to `cp`) and the FPU never sees a partial instruction. A store-class instruction
// (FST, FIST, FNSTCW, FNSTSW, FNSTENV, FNSAVE) and FNSTSW AX need the FPU's answer at W: their START is committed by
// the first micro-op before W waits for the pieces; if a store piece then faults, W sends ABORT (fpu.v's abort
// restores its state at the instruction's start) and the CPU drops what the FPU had already sent, up to MARK.
//
// What W waits for (all from registers, section 3): a full CF (registered count), a store / AX piece not yet in
// (registered RF pointers), and - for FWAIT and the waiting (non-control) ESC instructions while an unmasked error
// may be pending - the FPU to catch up (snapshot count == instructions sent). "May be pending" is decided from the
// last snapshot: ES = 0 and all six exceptions masked (then no instruction but FLDCW / FLDENV / FRSTOR / an ABORT can
// set ES - those set `wild` until the FPU has caught up). With CR0.NE = 1 a pending error raises #MF (vector 16) at
// that instruction; with CR0.NE = 0 the FPU's ES goes out as IRQ 13 (fpu_irq13), as core 2 does, and FWAIT waits for
// the FPU to catch up only (not for ES = 0: as IGNNE#).
// The hold itself (fp_hold) is one register (`hr`, the hold function of the next cycle's state) ANDed with W's valid
// bit, so it adds no levels to the pipeline's hold chain.
`include "c3_defs.vh"
`include "c3_jit.vh"
module c3_fpu(
`ifdef DEBUG_SNAP
    output reg  [127:0] dg_fp,              // (snapshot) c3_fpu's protocol state and c3_fpx's (dwords 56-59)
`endif
    input               clk,
    input               rst_n,
    input               clk_fpu,
    // E -> W (the micro-op entering W)
    input               e_go,
    input       [`UW-1:0] e_u,
    input       [31:0]  e_lin,
    // W
    input               w_v,
    input       [`UW-1:0] w_u,
    input       [63:0]  w_ld,               // a load piece's data
    input               cmt,                // W commits its micro-op
    input               undo,               // W restarts the instruction (a load walk) or faults
    input               w_flt,              // W faults
    input       [31:0]  cr0,
    input               vm,                 // EFLAGS.VM (E's image, sampled with e_go)
    input       [15:0]  cs_sel,
    input       [31:0]  cs_base,
`ifdef PROFILE_WHY
    output              why_mw,             // (PROFILE_WHY: c3_why) W waits for the FPU to catch up (FWAIT, x87 error check)
`endif
    output              fp_hold,            // W waits (own_w)
    output              fp_mf,              // W faults with #MF
    output              fp_ld,              // W's FNSTSW AX takes the status word this cycle (fp_d)
    output      [31:0]  fp_d,
    output              fp_skip,            // (unused: 0)
    output              fp_fill,            // a store piece's data for the store queue's oldest pending entry (fp_fdat;
    output              fp_fskip,           // ... fp_fskip: the FPU suppressed the store - the entry writes nothing)
    output      [31:0]  fp_fdat,
    input               sq_pend,            // the store queue holds a pending entry (registered there)
    output              fp_axp,             // W's FNSTSW AX has no value yet (forwarding: result not ok)
    output              w_sdok,             // W's store data is valid (the store-queue check may forward it)
    output              irq13
);
localparam [1:0] RK_PIECE = 2'd0, RK_SKIP = 2'd1, RK_AX = 2'd2, RK_MARK = 2'd3;
function [5:0] g2b(input [5:0] g);
    g2b = { g[5], ^g[5:4], ^g[5:3], ^g[5:2], ^g[5:1], ^g[5:0] };
endfunction
function [5:0] b2g(input [5:0] b); b2g = b ^ (b >> 1); endfunction

//==============================================================================================================
// W's micro-op (class C_FPU; IMM: see c3_decode's x87 block)
//==============================================================================================================
wire [31:0] im   = w_u[`U_IMM];
reg         w_isf;                          // W's micro-op is C_FPU (registered with e_go)
wire        wf   = w_v && w_isf;
wire        first = im[12], ldp = im[13], stp = im[14], axi = im[15], wty = im[16], fwt = im[17], wld = im[18], wrd = im[19];
wire        stc  = im[20];
wire        last = w_u[`U_LAST];
wire        ne   = cr0[5];
`C3_JIT(j_cf, jit_cf, 10, clk)        // (C3_JITTER) CF reported full
`C3_JIT(j_sna, jit_sna, 11, clk)      // ... a snapshot acknowledged later
`C3_JIT(j_fil, jit_fil, 15, clk)      // ... a store piece taken from RF later

// CPU-domain registers
reg  [5:0]  wp, cp;                         // CF write / commit pointers
reg  [5:0]  sent;                           // instructions (START / ABORT) committed into CF
reg         cf_ok;                          // CF has room for two more entries
reg         wildp;                          // an instruction that may change the masks / ES was sent since the FPU caught up
reg         snt;                            // W's store-class instruction has sent its START
reg         open;                           // ... a store-class one: its pieces may still fault (ABORT)
reg  [3:0]  dcnt;                           // ABORTs sent whose MARK has not come back yet
wire        drain = dcnt != 4'd0;           // dropping RF entries up to the MARK of the last ABORT
reg         fdn;                            // W's FNSTSW AX has its value (w_res)
reg         axok;                           // (registered) the snapshot is current: FNSTSW AX may take its status word
reg  [5:0]  rp;                             // RF read pointer
reg  [5:0]  s_cnt;                          // the FPU's snapshot: instructions done, status word, all exceptions masked
reg  [15:0] s_sw;
reg         s_msk;
wire        s_es = s_sw[7];
reg  [31:0] f_eip, f_csb;
reg         f_pm;            // registered as the micro-op enters W
wire [5:0]  cf_rpg, rf_wpg;                 // (FPU domain, Gray)
reg  [5:0]  cf_rps1, cf_rps2, rf_wps1, rf_wps2;
wire [5:0]  rf_wpb;                         // (C3_FPX_DIRECT: the RF write pointer, binary, from c3_fpx's register)
`ifdef C3_FPX_DIRECT
wire [5:0]  cf_rp = g2b(cf_rps2), rf_wp = rf_wpb;
`else
wire [5:0]  cf_rp = g2b(cf_rps2), rf_wp = g2b(rf_wps2);
`endif

// (fpstall) how far the snapshot is behind: lag = sent - the snapshot's count, exact when a snapshot comes in (the FPU is
// then less than 64 instructions behind: CF holds 32 entries) and saturating at 64 after it. Comparing the 6-bit counts
// alone, a snapshot 64 instructions old (the FPU busy all along, never quiet) looked current: FWAIT / FNSTSW AX went on
// early (FNSTSW AX with an old status word) and `wildp` cleared
reg  [6:0]  lag;
wire        caught = lag == 7'd0;
wire        safe   = ~wildp && ~s_es && s_msk;
// (timing: W's hold is a few levels from flip-flops) the verdicts are registered - from the state a cycle earlier,
// and only if nothing was sent and no snapshot came in that cycle: the state then can only have become safer
// (`wildp` cleared), so a stale "go" is never wrong
reg         go_r, mf_r;
wire        mfchk  = wf && (fwt || (first && wty)) && ~snt;
wire        mwait  = mfchk && ~go_r && (ne || fwt);
// (merge cyc: fp_mf joins W's fault -> own_w -> the hold chain, 13 levels from mf_r; now one register `mfq` = this
//  function of the next cycle's state, as `hr` below: mfchk && ne && mf_r)
reg         mfq;
wire [31:0] e_im  = e_u[`U_IMM];
wire        e_isf = e_u[`U_CLS] == `C_FPU;
assign      fp_mf  = w_v && mfq;
wire        pneed  = wf && ~fwt && ~axi && (ldp || (first && ~(stp && snt)));
// W's hold is a register (timing: it joins the pipeline's hold chain): `hr` is this function of the next cycle's state,
// for the micro-op E hands over (e_go) or for W's own one (it stays: cmt and w_flt make W's valid bit drop)
function hfun(input isf, input [31:0] m, input sn, input fd, input ok, input go, input ne_);
    hfun = isf && ((((m[17] || (m[12] && m[16])) && ~sn && ~go && (ne_ || m[17]))) ||
                   (~m[17] && ~m[15] && (m[13] || (m[12] && ~(m[14] && sn))) && ~ok) ||
                   (m[15] && ~fd));
endfunction
reg         hr;
assign      fp_hold = w_v && hr;
`ifdef PROFILE_WHY
assign      why_mw  = mwait;
`endif

wire        pushS  = wf && first && stp && ~snt && ~mwait && ~fp_mf && cf_ok && ~w_flt;
wire        pushL  = cmt && wf && ~fwt && (ldp || (first && ~stp && ~axi));
wire        pushA  = open && (w_flt || undo);
wire        push   = pushS || pushL || pushA;
wire        ccmt   = pushS || pushA || (pushL && last);       // the instruction's entries become visible
wire        rew    = undo && ~open && ~push;
// the same without the late terms (cmt, undo, w_flt): what W's micro-op may push this cycle
wire        pushS_p = wf && first && stp && ~snt && ~mwait && ~fp_mf && cf_ok;
// (two cases: E hands W a micro-op (e_go), so W's own one commits; or W's micro-op stays - it does not commit)
wire        ccmt_p  = pushS_p || open || (wf && ~fwt && last && (ldp || (first && ~stp && ~axi)));
wire        wild_p  = open || (wf && ~fwt && last && wld);
wire        ccmt_s  = pushS_p || open;

// the command entry: [0] start, [1] abort, [2] data valid, [3] op16, [4] pm, [15:5] opcode, [47:16] ip, [63:48] cs,
// [95:64] dp, [127:96] data
wire        e_st   = pushS || (pushL && first);
wire [31:0] e_dat  = wrd ? { 16'd0, w_ld[15:0] } : w_ld[31:0];
wire [127:0] cf_d  = { e_dat, w_lin_off, cs_sel, f_eip + f_csb, im[10:0], f_pm, im[11], pushL && ldp, pushA, e_st };
reg  [31:0] w_lin_off_r;
wire [31:0] w_lin_off = w_lin_off_r;
(* ram_style = "distributed" *) reg [127:0] cf_mem [0:31];
always @(posedge clk) if(push) cf_mem[wp[4:0]] <= cf_d;

// the RF head (FPU domain's memory, read here at rp)
wire [33:0] rf_q;
wire        rf_have = rp != rf_wp;
wire [1:0]  rk = rf_q[33:32];
// RF entries in order: the pieces of store-class instructions (into the store queue's pending entries: W committed
// them without their data), then - after an ABORT - the rest of that instruction up to MARK (dropped)
// (gate) while ABORTs are outstanding every RF entry belongs to an aborted try (they come in order): the entries are
// dropped up to the last ABORT's MARK even if the store queue already holds the retried instruction's pending entry.
// That happens when the FPU is far behind: a store-class instruction faults on its store (ABORT), the #PF / #NM
// handler runs, the retry commits its store, all before the FPU sends the first try's piece. Filling then took the
// first try's piece, and every later x87 store took the one before its own (x87_sys seeds 3 and 4: FNSTCW to a page
// the IRQ handler had unmapped, then FISTP wrote FNSTCW's value). A second ABORT before the first MARK counts too.
wire        fill   = sq_pend && rf_have && ~drain && ~j_fil;
wire        popd   = drain && rf_have;
assign fp_fill  = fill;
assign fp_fskip = rk == RK_SKIP;
assign fp_fdat  = rf_q[31:0];
// FNSTSW AX is not sent: once the FPU has caught up, the snapshot's status word is the answer
assign fp_ld   = wf && axi && ~fdn && axok;
assign fp_d    = { 16'd0, s_sw };
assign fp_skip = 1'b0;
assign fp_axp  = wf && axi && ~fdn;
assign w_sdok  = ~(wf && stp);

// the snapshot handshake (FPU -> CPU)
wire        sn_req;
wire [22:0] sn_d;
reg         sn_r1, sn_r2, sn_ack;
reg         fe1, fe2;
wire        fpu_ferr;
assign irq13 = fe2 && ~ne;

wire [5:0]  wp_n = rew ? cp : wp + { 5'd0, push };
wire        cf_ok_n = (wp - cf_rp) <= 6'd29 && ~j_cf;               // (a push this cycle counted in: no adder behind cmt)
// go: safe (and it stays so unless a wild instruction is sent), or caught up without an error (unless something is
// sent); never in the cycle a snapshot comes in
// (the cycle a snapshot comes in, its data - stable in sn_d - is used at once)
`ifdef C3_FPX_DIRECT
wire        snap = sn_req != sn_ack && ~j_sna;  // (sn_req / sn_d: c3_fpx's registers)
`else
wire        snap = sn_r2 != sn_ack && ~j_sna;
`endif
wire        x_es  = snap ? sn_d[8] : s_es;
wire        x_c   = snap ? sn_d[22:17] == sent : lag == 7'd0;
wire        x_safe = ~wildp && ~x_es && (snap ? sn_d[0] : s_msk);
// (quake) with CR0.NE = 0 a pending error does not stop FWAIT: it waits for the FPU to catch up only (core 2, a PC's
// IGNNE# / QEMU; the error goes out as IRQ 13). Waiting for ES = 0 there froze the core for good: an interrupt is only
// taken where an instruction commits, so the IRQ 13 handler that clears ES could never run (Quake's floor(), CWSDPMI).
wire        x_ok  = ~x_es || ~ne;
wire        go_n = (x_safe && ~wild_p) || (x_c && x_ok && ~ccmt_p);      // (e_go)
wire        go_s = (x_safe && ~open)   || (x_c && x_ok && ~ccmt_s);      // (W stays)
wire        mf_n = ~x_safe && x_c && x_es && ~ccmt_p;
wire        mf_s = ~x_safe && x_c && x_es && ~ccmt_s;
reg  [5:0]  cp_g;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        wp <= 6'd0; cp <= 6'd0; cp_g <= 6'd0; sent <= 6'd0; cf_ok <= 1'b0; wildp <= 1'b1; snt <= 1'b0; open <= 1'b0;
        go_r <= 1'b0; mf_r <= 1'b0; mfq <= 1'b0; hr <= 1'b0; dcnt <= 4'd0; fdn <= 1'b0; rp <= 6'd0; s_cnt <= 6'd0; lag <= 7'd0; s_sw <= 16'd0; s_msk <= 1'b0;
        axok <= 1'b0;
        cf_rps1 <= 6'd0; cf_rps2 <= 6'd0; rf_wps1 <= 6'd0; rf_wps2 <= 6'd0; sn_r1 <= 1'b0; sn_r2 <= 1'b0; sn_ack <= 1'b0;
        fe1 <= 1'b0; fe2 <= 1'b0;
    end
    else begin
`ifdef C3_FPU_ASYNC
        cf_rps1 <= cf_rpg; cf_rps2 <= cf_rps1; rf_wps1 <= rf_wpg; rf_wps2 <= rf_wps1;
        sn_r1 <= sn_req; sn_r2 <= sn_r1; fe1 <= fpu_ferr; fe2 <= fe1;
`else   // (fpu3 on this clock: one register a crossing)
        cf_rps2 <= cf_rpg; rf_wps2 <= rf_wpg; sn_r2 <= sn_req; fe2 <= fpu_ferr;
`endif
        if(snap) begin sn_ack <= ~sn_ack; s_cnt <= sn_d[22:17]; s_sw <= sn_d[16:1]; s_msk <= sn_d[0]; end
        wp <= wp_n;
        if(ccmt) begin cp <= wp + 6'd1; cp_g <= b2g(wp + 6'd1); end
        cf_ok <= cf_ok_n;
        // (W emptied without e_go: go_r / mf_r of the "stays" case are used by no micro-op; the next cycle's are exact)
        go_r  <= e_go ? go_n : go_s;
        mf_r  <= e_go ? mf_n : mf_s;
        mfq   <= e_go ? e_isf && (e_im[17] || (e_im[12] && e_im[16])) && ne && mf_n
                      : w_isf && (fwt || (first && wty)) && ~(snt || pushS_p) && ne && mf_s;    // (stays: no cmt / w_flt)
        axok  <= x_c && ~(e_go ? ccmt_p : ccmt_s);
        hr    <= e_go ? hfun(e_u[`U_CLS] == `C_FPU, e_u[`U_IMM], 1'b0, 1'b0, cf_ok_n, go_n, ne)
                      : hfun(w_isf, im, snt || pushS_p, fdn || fp_ld, cf_ok_n, go_s, ne);   // (stays: no cmt)
        if(ccmt) sent <= sent + 6'd1;
        if(snap) lag <= { 1'b0, sent + { 5'd0, ccmt } - sn_d[22:17] };
        else if(ccmt && ~lag[6]) lag <= lag + 7'd1;
        if(pushA || (pushL && last && wld)) wildp <= 1'b1; else if(caught) wildp <= 1'b0;
        // (the START may go in the cycle its first piece commits: then the instruction is over / W moves on)
        if(pushS && ~cmt) snt <= 1'b1; else if(e_go || cmt || w_flt) snt <= 1'b0;
        if(pushS && stc && ~(cmt && last)) open <= 1'b1; else if((cmt && last) || pushA) open <= 1'b0;
        dcnt <= dcnt + { 3'd0, pushA } - { 3'd0, popd && rk == RK_MARK };
        if(fp_ld) fdn <= 1'b1; else if(e_go || cmt) fdn <= 1'b0;
        if(fill || popd) rp <= rp + 6'd1;
    end
end
always @(posedge clk) if(e_go) begin
    w_isf <= e_u[`U_CLS] == `C_FPU;
    f_eip <= e_u[`U_NXT] - { 28'd0, e_u[`U_ILEN] };
    f_csb <= (e_u[`U_PM] && ~vm) ? 32'd0 : cs_base;
    f_pm  <= e_u[`U_PM] && ~vm;
    w_lin_off_r <= e_lin - e_u[`U_SB];
end

//==============================================================================================================
// the FPU domain
//==============================================================================================================
wire [5:0]  cf_rp_f;
`ifdef DEBUG_SNAP
wire [63:0] dg_fx;
always @(posedge clk)
    dg_fp <= { dg_fx,
               dcnt, lag, open, snt, wildp, go_r, mf_r, mfq, hr, fdn, axok, cf_ok, s_es, s_msk, s_cnt, 3'd0,
               wp, cp, sent, rp, rf_wp, 2'd0 };
`endif
c3_fpx fpx(
`ifdef DEBUG_SNAP
           .dg_fx(dg_fx),
`endif
           .clk_fpu(clk_fpu), .rst_n(rst_n), .cf_wpg(cp_g), .cf_wpb(cp), .cf_q(cf_mem[cf_rp_f[4:0]]), .cf_rp(cf_rp_f), .cf_rpg(cf_rpg),
           .rf_rpg(b2g(rp)), .rf_ra(rp[4:0]), .rf_q(rf_q), .rf_wpg(rf_wpg), .rf_wpb(rf_wpb),
           .sn_ack(sn_ack), .sn_req(sn_req), .sn_d(sn_d), .ferr(fpu_ferr));

// synthesis translate_off
always @(posedge clk) if(rst_n) begin
    if(fill && rk != RK_PIECE && rk != RK_SKIP)
        $display("[c3 fpu] ERROR %0t a store piece expected, the FPU sent kind %0d", $time, rk);
    if(push && $test$plusargs("c3fpu"))
        $display("[c3 fpu] %0t push %s%s%s op %h data %h wp %0d cp %0d sent %0d", $time, e_st ? "START " : "", pushA ? "ABORT " : "",
                 (pushL && ldp) ? "DATA " : "", im[10:0], e_dat, wp, cp, sent);
    if((fill || popd) && $test$plusargs("c3fpu"))
        $display("[c3 fpu] %0t pop kind %0d data %h%s", $time, rk, rf_q[31:0], popd ? " (dropped)" : "");
    if(fp_mf && $test$plusargs("c3fpu")) $display("[c3 fpu] %0t #MF", $time);
end
// synthesis translate_on
endmodule

//==============================================================================================================
// c3_fpx: the FPU's clock domain - CF's reader, the FPU, RF's writer, the snapshot
//==============================================================================================================
module c3_fpx(
`ifdef DEBUG_SNAP
    output reg  [63:0]  dg_fx,
`endif
    input               clk_fpu,
    input               rst_n,              // (asynchronous; released through two flip-flops here)
    input       [5:0]   cf_wpg,             // CF commit pointer (CPU, Gray)
    input       [5:0]   cf_wpb,             // (C3_FPX_DIRECT: the same, binary - the CPU's register)
    input       [127:0] cf_q,               // CF entry at cf_rp
    output reg  [5:0]   cf_rp,
    output reg  [5:0]   cf_rpg,
    input       [5:0]   rf_rpg,             // RF read pointer (CPU, Gray)
    input       [4:0]   rf_ra,              // (the CPU's read address, binary)
    output      [33:0]  rf_q,
    output reg  [5:0]   rf_wpg,
    output      [5:0]   rf_wpb,             // (C3_FPX_DIRECT: RF write pointer, binary)
    input               sn_ack,
    output reg          sn_req,
    output reg  [22:0]  sn_d,
    output              ferr
);
localparam [1:0] RK_PIECE = 2'd0, RK_SKIP = 2'd1, RK_AX = 2'd2, RK_MARK = 2'd3;
localparam [2:0] S_I = 3'd0, S_IN = 3'd1, S_OUT = 3'd2, S_AX = 3'd3;
function [5:0] g2b(input [5:0] g);
    g2b = { g[5], ^g[5:4], ^g[5:3], ^g[5:2], ^g[5:1], ^g[5:0] };
endfunction
function [5:0] b2g(input [5:0] b); b2g = b ^ (b >> 1); endfunction

reg  [1:0]  rs;
always @(posedge clk_fpu or negedge rst_n) if(!rst_n) rs <= 2'b00; else rs <= { rs[0], 1'b1 };
wire        frn = rs[1];

reg  [5:0]  wg1, wg2, rg1, rg2;
reg  [5:0]  rf_wp;
assign      rf_wpb = rf_wp;
`ifdef C3_FPX_DIRECT
wire [5:0]  cf_wp = cf_wpb;
wire        sn_ackx = sn_ack;
`else
wire [5:0]  cf_wp = g2b(wg2);
wire        sn_ackx = sn_ack2;
`endif
wire [5:0]  rf_rp = g2b(rg2);
wire        rf_space = (rf_wp - rf_rp) < 6'd30;
(* ram_style = "distributed" *) reg [33:0] rf_mem [0:31];
assign rf_q = rf_mem[rf_ra];

// the head entry
reg         h_v;
reg  [127:0] h;
wire        h_st = h[0], h_ab = h[1], h_dv = h[2];
// the FPU's inputs
reg         f_start, f_abort, f_dinv, f_ack;
reg  [31:0] f_din;
reg  [10:0] c_opc;
reg         c_op16, c_pm;
reg  [31:0] c_ip, c_dp;
reg  [15:0] c_cs;
wire [10:0] opc = (~f_start && h_v && h_st) ? h[15:5] : c_opc;    // what the FPU sees as the next opcode (busy)
wire        busy, busy_run, idle, out_valid, out_word, out_skip, ax_we, unimpl;
wire [31:0] dout;
wire [15:0] ax, status, control;
`ifdef FPU_OLD
fpu fpu_inst(.clk(clk_fpu), .rst_n(frn), .start(f_start), .abort(f_abort), .opcode(opc), .op16(c_op16), .pm(c_pm),
             .ip(c_ip), .cs(c_cs), .dp(c_dp), .ds(16'd0),
             .din(f_din), .din_valid(f_dinv), .dout(dout), .out_valid(out_valid), .out_word(out_word), .out_skip(out_skip),
             .dout_ack(f_ack), .busy(busy), .busy_run(busy_run), .idle(idle), .ax_we(ax_we), .ax(ax), .ferr(ferr),
             .status(status), .control(control), .unimpl(unimpl));
`elsif FPU3N
`ifdef C3_FPX_DIRECT
// (direct: the start, its fields and the load pieces come from the CF head in the cycle they are taken; a store piece
//  is acknowledged in the cycle it is written to RF, so the pieces go one a cycle)
fpu3n fpu_inst(.clk(clk_fpu), .rst_n(frn), .start(go_st), .abort(f_abort), .opcode(h[15:5]), .op16(h[3]), .pm(h[4]),
             .ip(h[47:16]), .cs(h[63:48]), .dp(h[95:64]), .ds(16'd0),
             .din(h[127:96]), .din_valid(x_dinv), .dout(dout), .out_valid(out_valid), .out_word(out_word), .out_skip(out_skip),
             .dout_ack(o_pc),
`else
fpu3n fpu_inst(.clk(clk_fpu), .rst_n(frn), .start(f_start), .abort(f_abort), .opcode(opc), .op16(c_op16), .pm(c_pm),
             .ip(c_ip), .cs(c_cs), .dp(c_dp), .ds(16'd0),
             .din(f_din), .din_valid(f_dinv), .dout(dout), .out_valid(out_valid), .out_word(out_word), .out_skip(out_skip),
             .dout_ack(f_ack),
`endif .busy(busy), .busy_run(busy_run), .idle(idle), .ax_we(ax_we), .ax(ax), .ferr(ferr),
             .status(status), .control(control), .unimpl(unimpl));
`else
fpu3 fpu_inst(.clk(clk_fpu), .rst_n(frn), .start(f_start), .abort(f_abort), .opcode(opc), .op16(c_op16), .pm(c_pm),
             .ip(c_ip), .cs(c_cs), .dp(c_dp), .ds(16'd0),
             .din(f_din), .din_valid(f_dinv), .dout(dout), .out_valid(out_valid), .out_word(out_word), .out_skip(out_skip),
             .dout_ack(f_ack), .busy(busy), .busy_run(busy_run), .idle(idle), .ax_we(ax_we), .ax(ax), .ferr(ferr),
             .status(status), .control(control), .unimpl(unimpl));
`endif
// the head's class
wire [4:0]  d_n;
wire [26:0] d_wm;
wire        d_ld, d_st, d_ctl, d_ax;
fpu_decode dec(.opcode(h[15:5]), .op16(h[3]), .n(d_n), .word_mask(d_wm), .load(d_ld), .store(d_st), .ctrl(d_ctl), .ax(d_ax));

reg  [2:0]  st;
reg  [4:0]  k, r_n;
reg         gap, pv, axl;
reg  [31:0] pdat;
reg  [15:0] axv;
reg  [5:0]  started;
reg         sn_new;                         // (snap64) something was started since the last snapshot
reg  [1:0]  q;
reg         sn_a1, sn_ack2;
`C3_JIT(j_st, jit_st, 1, clk_fpu)     // (C3_JITTER) a START, a load piece, a CF entry, a store piece's acknowledge,
`C3_JIT(j_in, jit_in, 2, clk_fpu)     //  a snapshot, an ABORT, FNSTSW AX's value: each taken later
`C3_JIT(j_tk, jit_tk, 3, clk_fpu)
`C3_JIT(j_ack, jit_ack, 4, clk_fpu)
`C3_JIT(j_sn, jit_sn, 5, clk_fpu)
`C3_JIT(j_ab, jit_ab, 6, clk_fpu)
`C3_JIT(j_ax, jit_ax, 7, clk_fpu)
wire        quiet = st == S_I && ~f_start && ~f_abort && ~f_dinv && idle;
wire        go_ab = st == S_I && h_v && h_ab && ~f_start && rf_space && ~j_ab;
// (~f_abort: C3_FPX_DIRECT's start is not registered, so a START right behind an ABORT - a store's retry after W undid
//  it, e.g. a TLB walk - would reach fpu3n in the cycle of the registered abort, which wipes it (a_v, sbusy): fpx then
//  waits in S_OUT for pieces that never come, the CPU's pending store entry never fills - the Quake hard stall)
wire        go_st = st == S_I && h_v && h_st && ~busy && ~f_start && ~f_abort && ~j_st;
wire        go_in = st == S_IN && ~pv && h_v && ~h_st && ~h_ab && ~j_in;           // a load piece from the head
`ifdef C3_FPX_DIRECT
wire        x_dinv = (go_st && d_ld && d_n != 5'd0 && h_dv) || go_in;     // (fpu3n's din: h[127:96])
`endif
wire        h_use = go_ab || go_st || go_in;
wire        take  = (~h_v || h_use) && cf_rp != cf_wp && ~j_tk;                       // (the head refills as it is used)
// RF writes, decided and written in the same cycle
wire        o_pc  = st == S_OUT && ~gap && out_valid && rf_space && ~j_ack;   // (C3_FPX_DIRECT: gap stays 0)
wire        o_sk  = st == S_OUT && ~gap && out_skip && ~out_valid && rf_space && ~j_ack;
wire        o_ax  = st == S_AX && axl && rf_space && ~j_ax;
wire        rf_we = go_ab || o_pc || o_sk || o_ax;
wire [33:0] rf_wd = go_ab ? { RK_MARK, 32'd0 } : o_ax ? { RK_AX, 16'd0, axv } : o_sk ? { RK_SKIP, 32'd0 } :
                    { RK_PIECE, out_word ? { 16'd0, dout[15:0] } : dout };

always @(posedge clk_fpu or negedge frn) begin
    if(!frn) begin
        wg1 <= 6'd0; wg2 <= 6'd0; rg1 <= 6'd0; rg2 <= 6'd0; cf_rp <= 6'd0; cf_rpg <= 6'd0; rf_wp <= 6'd0; rf_wpg <= 6'd0;
        h_v <= 1'b0; f_start <= 1'b0; f_abort <= 1'b0; f_dinv <= 1'b0; f_ack <= 1'b0; st <= S_I; k <= 5'd0; r_n <= 5'd0;
        gap <= 1'b0; pv <= 1'b0; axl <= 1'b0; started <= 6'd0; q <= 2'd0; sn_req <= 1'b0; sn_d <= 23'd0; sn_new <= 1'b0;
        c_opc <= 11'd0; c_op16 <= 1'b0; c_pm <= 1'b0; sn_a1 <= 1'b0; sn_ack2 <= 1'b0;
    end
    else begin
`ifdef C3_FPU_ASYNC
        wg1 <= cf_wpg; wg2 <= wg1; rg1 <= rf_rpg; rg2 <= rg1; sn_a1 <= sn_ack; sn_ack2 <= sn_a1;
`else
        wg2 <= cf_wpg; rg2 <= rf_rpg; sn_ack2 <= sn_ack;
`endif
        f_start <= 1'b0; f_abort <= 1'b0; f_dinv <= 1'b0; f_ack <= 1'b0;
        if(ax_we) begin axl <= 1'b1; axv <= ax; end
        if(take) begin h_v <= 1'b1; h <= cf_q; cf_rp <= cf_rp + 6'd1; cf_rpg <= b2g(cf_rp + 6'd1); end
        else if(h_use) h_v <= 1'b0;
        if(rf_we) begin rf_wp <= rf_wp + 6'd1; rf_wpg <= b2g(rf_wp + 6'd1); end
        if(go_ab) begin f_abort <= 1'b1; started <= started + 6'd1; end
`ifdef C3_FPX_DIRECT
        if(go_st) begin
            started <= started + 6'd1; c_opc <= h[15:5];
            k <= (d_ld && h_dv) ? 5'd1 : 5'd0; r_n <= d_n; gap <= 1'b0; pv <= 1'b0;
            if(d_ld && d_n > ((h_dv) ? 5'd1 : 5'd0)) st <= S_IN;
            else if(d_st && d_n != 5'd0) st <= S_OUT;
            else if(d_ax) st <= S_AX;
        end
        if(go_in) begin k <= k + 5'd1; if(k + 5'd1 == r_n) st <= S_I; end
        if(st == S_OUT) begin
            if(o_pc || o_sk) begin k <= k + 5'd1; if(k + 5'd1 == r_n) st <= S_I; end
        end
`else
        if(go_st) begin
            f_start <= 1'b1; started <= started + 6'd1;
            c_opc <= h[15:5]; c_op16 <= h[3]; c_pm <= h[4]; c_ip <= h[47:16]; c_cs <= h[63:48]; c_dp <= h[95:64];
            k <= 5'd0; r_n <= d_n; gap <= 1'b1; pv <= 1'b0;
            if(d_ld && d_n != 5'd0) begin
                if(d_n == 5'd1 && ~d_wm[0] && h_dv) begin f_din <= h[127:96]; f_dinv <= 1'b1; end   // (with the start)
                else begin pdat <= h[127:96]; pv <= h_dv; st <= S_IN; end
            end
            else if(d_st && d_n != 5'd0) st <= S_OUT;
            else if(d_ax) st <= S_AX;
        end
        // load pieces: one a cycle from the cycle after the start (piece 0 came with the START entry)
        if(st == S_IN && (pv || go_in)) begin
            f_din <= pv ? pdat : h[127:96]; f_dinv <= 1'b1; pv <= 1'b0; k <= k + 5'd1; if(k + 5'd1 == r_n) st <= S_I;
        end
        // store pieces: one every other cycle (the FPU's next piece shows the cycle after its acknowledge)
        if(st == S_OUT) begin
            if(gap) gap <= 1'b0;
            else if(o_pc) begin f_ack <= 1'b1; gap <= 1'b1; k <= k + 5'd1; if(k + 5'd1 == r_n) st <= S_I; end
            else if(o_sk) begin k <= k + 5'd1; if(k + 5'd1 == r_n) st <= S_I; end
        end
`endif
        if(o_ax) begin axl <= 1'b0; st <= S_I; end
        // the snapshot {instructions done, status word, all masked}: only when the FPU is quiet (nothing running,
        // nothing pending - then all started instructions are done and the status word is final), so the one in
        // flight is never a stale intermediate state that would delay the next
        q <= quiet ? (q == 2'd3 ? q : q + 2'd1) : 2'd0;
        // (snap64) sent for every instruction started since the last one, not when the count differs: it is 6 bits, and exactly
        // 64 instructions without a quiet cycle and with the same status word gave the same snapshot - none was sent, and
        // FNSTSW AX / FWAIT waited for good (the board, 23 Dec 2026). A START in the snapshot's own cycle: `started` in it is
        // the count before it, so sn_new stays set
        // (C3_FPX_DIRECT: fpu3n's status word is final in its first idle cycle - its W updates it with the tag's
        //  busy bit - so no wait for a second one)
`ifdef C3_FPX_DIRECT
        if(sn_req == sn_ackx && quiet && ~j_sn && (sn_new || { status, &control[5:0] } != sn_d[16:0])) begin
`else
        if(sn_req == sn_ackx && quiet && ~j_sn && q != 2'd0 && (sn_new || { status, &control[5:0] } != sn_d[16:0])) begin
`endif
            sn_d <= { started, status, &control[5:0] }; sn_req <= ~sn_req; sn_new <= 1'b0;
        end
        if(go_st || go_ab) sn_new <= 1'b1;
    end
end
always @(posedge clk_fpu) if(rf_we) rf_mem[rf_wp[4:0]] <= rf_wd;


// synthesis translate_off
always @(posedge clk_fpu) if(frn && $test$plusargs("c3fpu")) begin
    if(take) $display("[c3 fpx] %0t take %h st %0d busy %b", $time, cf_q[15:0], st, busy);
`ifdef C3_FPX_DIRECT
    if(go_st) $display("[c3 fpx] %0t start op %h din %b %h", $time, h[15:5], x_dinv, h[127:96]);
    if(go_in) $display("[c3 fpx] %0t din %h", $time, h[127:96]);
`endif
    if(f_start) $display("[c3 fpx] %0t start op %h din %b %h", $time, c_opc, f_dinv, f_din);
    if(f_dinv && ~f_start) $display("[c3 fpx] %0t din %h", $time, f_din);
    if(f_abort) $display("[c3 fpx] %0t abort", $time);
    if(rf_we) $display("[c3 fpx] %0t rf kind %0d %h", $time, rf_wd[33:32], rf_wd[31:0]);
end
// (quake) the x87 error's origin: when ferr (ES) rises, the status / control words and the last 8 instructions started
// (opcode, IP, first data piece) and aborts, oldest first
reg  [10:0] fm_op [0:7];
reg  [31:0] fm_ip [0:7], fm_d [0:7];
reg  [1:0]  fm_k [0:7];                         // 1 start, 2 abort
reg  [2:0]  fm_p;
reg         fm_e;
integer     fm_i;
initial begin fm_p = 3'd0; fm_e = 1'b0; for(fm_i = 0; fm_i < 8; fm_i = fm_i + 1) fm_k[fm_i] = 2'd0; end
always @(posedge clk_fpu) if(frn) begin
    if(f_start || f_abort) begin
        fm_op[fm_p] <= c_opc; fm_ip[fm_p] <= c_ip; fm_d[fm_p] <= f_dinv ? f_din : 32'hxxxxxxxx; fm_k[fm_p] <= f_abort ? 2'd2 : 2'd1;
        fm_p <= fm_p + 3'd1;
    end
    fm_e <= ferr;
    if(ferr && ~fm_e) begin
        $display("[c3 ferr] %0t ES rises: status %h control %h", $time, status, control);
        for(fm_i = 0; fm_i < 8; fm_i = fm_i + 1)
            if(fm_k[(fm_p + fm_i) % 8] != 2'd0)
                $display("[c3 ferr]   %s op %h (esc %0d modrm %h) ip %h din %h", fm_k[(fm_p + fm_i) % 8] == 2'd2 ? "abort" : "start",
                         fm_op[(fm_p + fm_i) % 8], fm_op[(fm_p + fm_i) % 8][10:8], fm_op[(fm_p + fm_i) % 8][7:0],
                         fm_ip[(fm_p + fm_i) % 8], fm_d[(fm_p + fm_i) % 8]);
    end
end
always @(posedge clk_fpu) if(frn && unimpl) $display("[c3 fpx] %0t fpu: unimplemented opcode %h", $time, c_opc);
// synthesis translate_on
wire _unused = &{ 1'b0, busy_run, d_ctl, 1'b0 };
`ifdef DEBUG_SNAP
always @(posedge clk_fpu)
    dg_fx <= { h[15:5], out_valid, out_skip, busy_run, rf_space, sn_req, gap, pv, axl, ferr, unimpl, rf_wp, 5'd0,
               st, k, r_n, h_v, h_st, h_ab, busy, idle, quiet, cf_rp, started, 1'b0 };
`endif
endmodule
