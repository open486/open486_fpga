// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_dbg (DEBUG_SNAP builds only): core 3's debug snapshot record, printed by dbg_snap (hw/rtl/port/dbg_snap.v) and
// decoded by tools/board_run.py. Fed by c3_commit's registered event records (dg_*, one cycle after W's event: the
// registers are then the ones the event's delivery starts from - a fault's undo has happened). Registers only; it
// feeds nothing in the core.
//
// dbg_extra dwords (the layout board_run.py decodes; core 1's, with 65-74 core 3's own):
//   0-20   the trail: the last 7 control transfers W committed (linear from, linear to, ESP after), newest first;
//          frozen at the freeze, whose exception becomes entry 0: { linear EIP, EEEEEE:vector, error code }
//   21-23  0 here; pc_soc puts the PIC's state there (system clock): { 8'h0, master IMR ISR IRR },
//          { 8'h0, slave IMR ISR IRR }, { INTR, hold, 6'b0, the vector the PIC presents, 16'h0 }
//   24-35  the last 4 events of any kind (exception, INT n, hardware interrupt, single-step trap; any mode), newest
//          first, frozen at the freeze: linear EIP (a fault's own; an interrupt's / INT n's return EIP),
//          { CS, flags (7 hardware interrupt, 6 INT n / INT3 / INTO, 5 VM, 4 PE, 3 a fault while delivering an event,
//          1:0 CPL), vector }, ESP (before the delivery)
//   36 EFLAGS  37 CR0  38 the last event's vector (exception, INT n, interrupt; kept at the freeze)
//   39 transfers recorded
//   40 { hardware interrupts taken (16 bits, wrapping), the CPU's INTR vector (8), 4'b0, INTR, 1'b0, halted, frozen }
//   41-52  the last 4 exceptions in protected mode outside V86 (not INT n / INT3 / INTO; #PF and #NM included):
//          linear EIP, { 2'b0, CPL, 3'b0, VM, vector, error code }, CR2 - newest first, kept running after the freeze
//   53     (C3h6; layout C3E00002h) c3_decode's D1 / D2 state, taken every cycle until the freeze: { ring bytes 6, fend,
//          fpf, tqf, mka, d1_stop, pmk, pcnt 4, d2_v, own_d2, bad_now, d2_lim, d2_L 4, d2_cnt 4, ser_pend, qn full,
//          evh, fe_rs } - 54, 55 0
//   56-64  (stall3; layout C3E00001h) the units' state, taken every cycle until the freeze (registered in each unit,
//          so a cycle or two before it): fields MSB first -
//          56 c3_fpu { wp 6, cp 6, sent 6, rp 6, RF write pointer 6, 0 2 }
//          57 c3_fpu { dcnt 4, lag 7, open, snt, wildp, go_r, mf_r, mfq, hr, fdn, axok, cf_ok, s_es, s_msk, s_cnt 6, 0 3 }
//          58 c3_fpx { st 3, k 5, r_n 5, h_v, h START, h ABORT, busy, idle, quiet, cf_rp 6, started 6, 0 }
//          59 c3_fpx { head opcode 11, out_valid, out_skip, busy_run, rf_space, sn_req, gap, pv, axl, ferr, unimpl,
//             rf_wp 6, 0 5 }
//          60 c3_dmem { sq_n 3, q_pnd 4, q_dead 4, m_v, m_pend, m_cf, m_ri, m_use, m_have, m_ldu, m_sto, a2_v, a2_ld, sel_m,
//             sel_d, la_ok, mp_acc, e_wait, 0 6 }
//          61 W { w_v, own_w, cmt, w_st, w_flt, fp_hold, fp_mf, wk_need, wk_dn, wk_f, wk_req, ev_pend, int_r, w_io, io_dn,
//             srs_p, smc_p, w_hser, w_slow, w_cross, class 6, 0 6 }
//          62 c3_mem fetch { f_st 2, c_v, ic_busy, f_on, smc_hold, ws_v, cp_ok, ct_v, iq_flush, iq_n 4, pq_n 4, rc_held,
//             rc_trig, eb_trig, eb_req, b_state 2, wb_n 4, inv_fl, f_idle, 0 2 }
//          63 c3_mem spend
//          64 c3_mem engine { k_st 4, e_st 4, eng, ini, s_v, r_v, rp_v, r_bad, acc, wk_done, wk_flt, wk_ed, c_dead,
//             avm_read, avm_write, avm_waitrequest, 0 10 }
//   65     the count of those exceptions        66 the count of all exceptions and INT n (any mode)
//   at the freeze: 67 { CS, 6'b0, CPL, 7'b0, a fault while delivering an event }, 68 ECX, 69 EDX, 70 ESI, 71 EDI,
//          72 EBP, 73 EFLAGS
//   74     C3E00002h (marks this layout for board_run.py; C3E00001h: 5 exceptions in 41-55, no D1 / D2 state;
//          C3E00000h: 8 exceptions in 41-64, no unit state)
//   at the freeze: 75 { DS, ES }, 76 { SS, SS attributes }, 77 EAX, 78 EBX, 79 ESP
// The freeze: the first exception at ring 0 in protected mode outside V86 that is not #PF, #NM or #DB (nor INT n) -
// Windows' VMM takes none in normal operation; a protection error starts so (core 1 / core 2's rule).
// Or, set at run time (cfg, from the host over the UART: pc_soc's UART_KBD escape C3h + 8 bytes, board_run.py --freeze),
// cfg[8] = 1: the (count+1)-th exception (not INT n) that matches:
//   cfg[7:0] vector, cfg[9] any vector, cfg[10] CPL 0 only, cfg[11] in any mode (else protected mode outside V86 only),
//   cfg[12] CR2 check: (CR2[31:16] & cfg[63:48]) == cfg[47:32], cfg[13] ... inverted (freeze when it does NOT match),
//   cfg[23:16] count; cfg[14] (quake): hardware interrupts match too (their vector; the mode rule as above).
// (stallw) cfg[25]: the cfg[12] compare uses the faulting EIP[15:0] instead of CR2[31:16] (board_run.py ip=HHHH/MMMM).
// (stallw) Two freezes without an event: cfg[24] = 1 freezes at once ("freeze now", entry 0 vector FEh); and a stall
// watchdog: nothing committed (micro-op, exception, interrupt) for 2^26 clocks while not halted (0.9 s at 75 MHz)
// freezes (entry 0 vector FFh) - a core that retires nothing takes no interrupt, so no rule could fire. cfg[15] = 1
// turns the watchdog off. Both keep the trail's last entries: the ones before the stall.
// Commit trail (TR_N entries, block RAM, stops at the freeze): every committed micro-op, oldest overwritten:
//   { flags 12, linear EIP 32, value 32 (an x87 load micro-op: its data), linear address 32 } with flags = { register write, its index (4), ESP
//   write, store, instruction end, kind (2: 0 micro-op, 1 exception - value CR2, address { error, vector }, 2 interrupt
//   taken in HLT - address the vector), CPL (2) }; read by dbg_snap on its own clock (tr_clk / tr_ra -> tr_q),
//   tr_wp = the next entry to write (= the oldest).
//   (winfix) kind 3: a restart event, written when no micro-op commits (two 4-entry queues, the order between them and
//   the commits approximate - a 16-bit cycle stamp in the value): W's (A) flags { int / db / hlt, E redirect,
//   serializing, load walk, store restart, fault, E: PT, x_taken, 3, e_slow, non-jump PT }, EIP the restart EIP (a
//   non-jump PT alone: PTG), value { stamp, A0h, 7'b0, lost }, address E's micro-op's NXT; D2's (B) flags 0 + kind 3,
//   EIP fe_eip, value { stamp, B0h | { bad, call, ret }, 7'b0, lost }, address fe_nxt.
module c3_dbg #(parameter TR_AW = 11)(
    input               clk,
    input               rst_n,
    input       [63:0]  cfg,                // (any clock: quasi-static; synchronized here)
    input               dg_cm,
    input       [7:0]   dg_cf,
    input       [31:0]  dg_cv, dg_ca,
    input       [31:0]  dg_sd,              // (gdifix) the committing micro-op's store data
    input               dg_rv,              // (winfix) restart events: W's flush / a non-jump micro-op with PT (c3_commit)
    input       [9:0]   dg_rf,
    input       [31:0]  dg_re, dg_rx,
    input               fe_rs,              // ... D2's front-end restart (not under a flush): { bad, call, ret } kind,
    input       [2:0]   fe_k,               //     at fe_eip (D2's instruction's next EIP: fe_nxt)
    input       [31:0]  fe_eip, fe_nxt,
    input               tr_clk,
    input  [TR_AW-1:0]  tr_ra,
    output reg [107:0]  tr_q,
    output reg [TR_AW-1:0] tr_wp,
    input               dg_exc, dg_soft, dg_evp, dg_xfer, dg_int,
    input       [7:0]   dg_vec, dg_ivec,
    input       [15:0]  dg_err,
    input       [31:0]  dg_cr2, dg_from, dg_fbase, dg_to, dg_iret,
    input               halted, int_do,
    input       [7:0]   int_vec,
    input       [255:0] gpr,                // EAX..EDI
    input       [95:0]  sels,
    input       [383:0] descs,
    input       [31:0]  eflags, cr0,
    input       [1:0]   cpl,
    input       [287:0] dg_st,              // (stall3) the units' state: dwords 56-64 (registered there), frozen here
    input       [31:0]  dg_dc,              // (C3h6) c3_decode's D1 / D2 state: dword 21 (registered there), frozen here
    input       [63:0]  dg_fx,              // (fetch hang) c3_mem's { f_ll[31:0], fp }: dwords 54, 55
    output      [2559:0] dbg_extra
);
wire [31:0] cs_base = { descs[64+56 +: 8], descs[64+16 +: 24] };       // (now: after a far transfer, the new CS)
wire        vm      = eflags[17];
wire        pmx     = cr0[0] && ~vm && dg_vec < 8'd32 && ~dg_soft;      // an exception for the list
wire [31:0] f_lin   = dg_fbase + dg_from;
reg  [31:0] t_from [0:6], t_to [0:6], t_sp [0:6];
reg  [31:0] e_ip [0:3], e_cv [0:3], e_sp [0:3];
reg  [15:0] i_cnt;
reg  [31:0] x_ip [0:4], x_ve [0:4], x_c2 [0:4];
reg  [287:0] st_r;
reg  [31:0] dc_r;
reg  [63:0] fx_r;
always @(posedge clk) if(~frz) begin st_r <= dg_st; dc_r <= dg_dc; fx_r <= dg_fx; end
reg  [31:0] fz [0:11];
reg  [31:0] t_cnt, x_cnt, a_cnt;
reg  [7:0]  lvec;
reg         frz;
(* ASYNC_REG = "TRUE" *) reg [63:0] cfg_s1, cfg_s2;
always @(posedge clk) begin cfg_s1 <= cfg; cfg_s2 <= cfg_s1; end
reg  [63:0] cf;                                                     // (the synchronized value, registered once more)
`ifdef SYNTHESIS
always @(posedge clk) cf <= cfg_s2;
`else
// (gdifix, simulation) +c3frz=HEX sets the rule instead of the UART (to try a rule on a test program)
reg  [63:0] sim_cf;
reg         sim_cfv;
initial sim_cfv = $value$plusargs("c3frz=%h", sim_cf);
always @(posedge clk) cf <= sim_cfv ? sim_cf : cfg_s2;
`endif
wire        c_mode  = (cf[11] || (cr0[0] && ~vm)) && (cf[9] || dg_vec == cf[7:0]) && (~cf[10] || cpl == 2'd0) && ~dg_soft;
// (stallw) cfg[25]: the compare is on the faulting instruction's EIP [15:0] (its offset in CS) instead of CR2[31:16]
// (stallw) cfg[26]: ... on CS's selector (the faulting instruction's: the exception is taken before its delivery loads CS)
wire [15:0] c_fld   = cf[26] ? sels[16 +: 16] : cf[25] ? dg_from[15:0] : dg_cr2[31:16];
wire        c_cr2   = ~cf[12] || (((c_fld & cf[63:48]) == cf[47:32]) ^ cf[13]);
// (quake) cfg[14]: hardware interrupts match too (vector cfg[7:0] or any, the same mode rule) - e.g. the first IRQ 13
wire        c_imat  = cf[14] && dg_int && dg_ivec != 8'd1 && (cf[11] || (cr0[0] && ~vm)) && (cf[9] || dg_ivec == cf[7:0]);
// (gdifix) cfg[27]: a store watch instead of an exception rule - the (count+1)-th committed store into the dword at
// page offset { cfg[29:28], cfg[7:0] } * 4 (any page, any size) whose data == cfg[63:32] (cfg[30]: any data). The
// freeze entry: vector FDh, from = the store's instruction, the third word = its data (board_run.py st=OOO[/DDDDDDDD])
// cfg[31]: instead, the store's instruction EIP[15:0] == cfg[47:32] and (cfg[30]: any) its data[15:0] == cfg[63:48]
wire        c_sdat  = cf[31] ? (dg_from[15:0] == cf[47:32] && (cf[30] || dg_sd[15:0] == cf[63:48])) : (cf[30] || dg_sd == cf[63:32]);
wire        c_smat  = dg_cm && dg_cf[1] && dg_ca[11:2] == { cf[29:28], cf[7:0] } && c_sdat;
wire        c_match = cf[27] ? c_smat : ((dg_exc && c_mode && c_cr2) || c_imat);
reg  [7:0]  c_cnt;
wire        frz_def = dg_exc && pmx && cpl == 2'd0 && dg_vec != 8'd14 && dg_vec != 8'd7 && dg_vec != 8'd1;
reg  [26:0] wd;                                                     // (stallw) clocks since the last commit / event
always @(posedge clk) if(!rst_n || dg_cm || dg_exc || dg_int || halted) wd <= 27'd0; else if(~wd[26]) wd <= wd + 27'd1;
wire        frz_wd  = wd[26] && ~cf[15];                            // the watchdog: no commit for 2^26 clocks
wire        frz_now = cf[24];                                       // freeze now (host)
wire        frz_ev  = cf[8] ? (c_match && c_cnt == cf[23:16]) : frz_def;
wire        frz_go  = (frz_ev || frz_wd || frz_now) && ~frz;
always @(posedge clk) if(!rst_n) c_cnt <= 8'd0; else if(c_match && ~frz && c_cnt != cf[23:16]) c_cnt <= c_cnt + 8'd1;
// the commit trail
(* ram_style = "block" *) reg [107:0] tr [0:(1 << TR_AW) - 1];
reg         tr_we;
reg [107:0] tr_d;
wire [31:0] i_lin = cs_base + dg_iret;
// (C3h6) the linear EIP after the last commit (CS base + the next EIP): the watchdog / host freeze entry's `from` - the
// snapshot's code window (dbg_snap: from - 40h) is then the stalled code, not FFFFFFC0
reg  [31:0] n_lin;
always @(posedge clk) if(dg_cm && ~frz) n_lin <= i_lin;
// (winfix) the restart-event queues
reg  [15:0] stamp;
reg  [107:0] qa [0:3];
reg  [107:0] qb [0:3];
reg  [1:0]  qa_w, qa_r, qb_w, qb_r;
reg  [2:0]  qa_n, qb_n;
reg         q_lost;
wire        slot  = ~(dg_cm || dg_exc || dg_int);
wire        a_pop = slot && qa_n != 3'd0;
wire        b_pop = slot && qa_n == 3'd0 && qb_n != 3'd0;
always @(posedge clk) begin
    stamp <= stamp + 16'd1;
    if(dg_rv && qa_n != 3'd4) qa[qa_w] <= { dg_rf[9:2], 2'd3, dg_rf[1:0], dg_re, stamp, 8'hA0, 7'd0, q_lost, dg_rx };
    if(fe_rs && qb_n != 3'd4) qb[qb_w] <= { 8'd0, 2'd3, 2'd0, fe_eip, stamp, 5'b10110, fe_k, 7'd0, q_lost, fe_nxt };
    if(!rst_n) begin qa_w <= 2'd0; qa_r <= 2'd0; qb_w <= 2'd0; qb_r <= 2'd0; qa_n <= 3'd0; qb_n <= 3'd0; q_lost <= 1'b0; end
    else begin
        if(dg_rv && qa_n != 3'd4) qa_w <= qa_w + 2'd1;
        if(fe_rs && qb_n != 3'd4) qb_w <= qb_w + 2'd1;
        if(a_pop) qa_r <= qa_r + 2'd1;
        if(b_pop) qb_r <= qb_r + 2'd1;
        qa_n <= qa_n + { 2'd0, dg_rv && qa_n != 3'd4 } - { 2'd0, a_pop };
        qb_n <= qb_n + { 2'd0, fe_rs && qb_n != 3'd4 } - { 2'd0, b_pop };
        if((dg_rv && qa_n == 3'd4) || (fe_rs && qb_n == 3'd4)) q_lost <= 1'b1;
    end
end
always @(posedge clk) begin
    tr_we <= rst_n && ~frz && (dg_cm || dg_exc || dg_int || a_pop || b_pop);
    tr_d  <= dg_exc ? { 8'd0, 2'd1, cpl, f_lin, dg_cr2, dg_err, 8'd0, dg_vec } :
             dg_cm  ? { dg_cf, 2'd0, cpl, f_lin, dg_cv, dg_ca } :
             dg_int ? { 8'd0, 2'd2, cpl, i_lin, 32'd0, 24'd0, dg_ivec } :
             a_pop  ? qa[qa_r] : qb[qb_r];
    if(!rst_n) tr_wp <= { TR_AW{1'b0} }; else if(tr_we) tr_wp <= tr_wp + 1'b1;
end
always @(posedge clk) if(tr_we) tr[tr_wp] <= tr_d;
always @(posedge tr_clk) tr_q <= tr[tr_ra];
integer i;
always @(posedge clk) begin
    if(!rst_n) begin
        frz <= 1'b0; t_cnt <= 32'd0; x_cnt <= 32'd0; a_cnt <= 32'd0; lvec <= 8'd0; i_cnt <= 16'd0;
        for(i = 0; i < 5; i = i + 1) begin x_ip[i] <= 32'd0; x_ve[i] <= 32'd0; x_c2[i] <= 32'd0; end
        for(i = 0; i < 7; i = i + 1) begin t_from[i] <= 32'd0; t_to[i] <= 32'd0; t_sp[i] <= 32'd0; end
        for(i = 0; i < 4; i = i + 1) begin e_ip[i] <= 32'd0; e_cv[i] <= 32'd0; e_sp[i] <= 32'd0; end
        for(i = 0; i < 12; i = i + 1) fz[i] <= 32'd0;
    end
    else begin
        if(dg_exc) a_cnt <= a_cnt + 32'd1;
        if(dg_int && dg_ivec != 8'd1) i_cnt <= i_cnt + 16'd1;
        if((dg_exc || dg_int) && ~frz) begin
            for(i = 3; i > 0; i = i - 1) begin e_ip[i] <= e_ip[i - 1]; e_cv[i] <= e_cv[i - 1]; e_sp[i] <= e_sp[i - 1]; end
            e_ip[0] <= dg_exc ? f_lin : cs_base + dg_iret;
            e_cv[0] <= { sels[16 +: 16], dg_int && dg_ivec != 8'd1, dg_exc && dg_soft, vm, cr0[0], dg_exc && dg_evp, 1'b0, cpl,
                         dg_exc ? dg_vec : dg_ivec };
            e_sp[0] <= gpr[4*32 +: 32];
        end
        if(~frz && dg_exc) lvec <= dg_vec; else if(~frz && dg_int) lvec <= dg_ivec;
        if(dg_exc && pmx) begin
            for(i = 4; i > 0; i = i - 1) begin x_ip[i] <= x_ip[i - 1]; x_ve[i] <= x_ve[i - 1]; x_c2[i] <= x_c2[i - 1]; end
            x_ip[0] <= f_lin; x_ve[0] <= { 2'd0, cpl, 3'd0, vm, dg_vec, dg_err }; x_c2[0] <= dg_cr2;
            x_cnt <= x_cnt + 32'd1;
        end
        if(frz_go) begin
            frz <= 1'b1;
            for(i = 6; i > 0; i = i - 1) begin t_from[i] <= t_from[i - 1]; t_to[i] <= t_to[i - 1]; t_sp[i] <= t_sp[i - 1]; end
            t_from[0] <= frz_ev ? ((dg_exc || cf[27]) ? f_lin : i_lin) : n_lin;
            t_to[0] <= { 24'hEEEEEE, ~frz_ev ? (frz_wd ? 8'hFF : 8'hFE) : cf[27] ? 8'hFD : dg_exc ? dg_vec : dg_ivec };
            t_sp[0] <= frz_ev && cf[27] ? dg_sd : frz_ev && dg_exc ? { 16'd0, dg_err } : 32'd0;
            fz[0] <= { sels[16 +: 16], 6'd0, cpl, 7'd0, dg_evp };
            fz[1] <= gpr[1*32 +: 32]; fz[2] <= gpr[2*32 +: 32]; fz[3] <= gpr[6*32 +: 32]; fz[4] <= gpr[7*32 +: 32];
            fz[5] <= gpr[5*32 +: 32]; fz[6] <= eflags;
            fz[7] <= { sels[3*16 +: 16], sels[0 +: 16] };                   // { DS, ES }
            fz[8] <= { sels[2*16 +: 16], descs[128+40 +: 16] };             // { SS, SS attributes }
            fz[9] <= gpr[0 +: 32]; fz[10] <= gpr[3*32 +: 32]; fz[11] <= gpr[4*32 +: 32];
        end
        else if(dg_xfer && ~frz) begin
            for(i = 6; i > 0; i = i - 1) begin t_from[i] <= t_from[i - 1]; t_to[i] <= t_to[i - 1]; t_sp[i] <= t_sp[i - 1]; end
            t_from[0] <= f_lin; t_to[0] <= cs_base + dg_to; t_sp[0] <= gpr[4*32 +: 32];
            t_cnt <= t_cnt + 32'd1;
        end
    end
end
wire [31:0] d [0:79];
genvar g;
generate for(g = 0; g < 7; g = g + 1) begin : g_t
    assign d[3*g] = t_from[g]; assign d[3*g+1] = t_to[g]; assign d[3*g+2] = t_sp[g];
end endgenerate
generate for(g = 0; g < 4; g = g + 1) begin : g_x
    assign d[41+3*g] = x_ip[g]; assign d[42+3*g] = x_ve[g]; assign d[43+3*g] = x_c2[g];
end endgenerate
assign d[53] = dc_r; assign d[54] = fx_r[63:32]; assign d[55] = fx_r[31:0];          // (C3E00002h: D1 / D2 in 53)
generate for(g = 0; g < 9; g = g + 1) begin : g_s assign d[56+g] = st_r[32*g +: 32]; end endgenerate
generate for(g = 0; g < 4; g = g + 1) begin : g_e
    assign d[24+3*g] = e_ip[g]; assign d[25+3*g] = e_cv[g]; assign d[26+3*g] = e_sp[g];
end endgenerate
assign d[21] = 32'd0; assign d[22] = 32'd0; assign d[23] = 32'd0;
assign d[36] = eflags; assign d[37] = cr0; assign d[38] = { 24'd0, lvec }; assign d[39] = t_cnt;
assign d[40] = { i_cnt, int_vec, 4'd0, int_do, 1'b0, halted, frz };
assign d[65] = x_cnt; assign d[66] = a_cnt;
generate for(g = 0; g < 7; g = g + 1) begin : g_f1 assign d[67+g] = fz[g]; end endgenerate
assign d[74] = 32'hC3E00002;
generate for(g = 0; g < 5; g = g + 1) begin : g_f2 assign d[75+g] = fz[7+g]; end endgenerate
generate for(g = 0; g < 80; g = g + 1) begin : g_o assign dbg_extra[32*g +: 32] = d[g]; end endgenerate

// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c3dbg")) begin
    if(dg_exc) $display("[c3 dbg] %0t exception %02h err %04h at %h (cpl %0d vm %b pe %b soft %b evp %b) cr2 %h%s%s", $time,
                        dg_vec, dg_err, f_lin, cpl, vm, cr0[0], dg_soft, dg_evp, dg_cr2, pmx ? " [list]" : "", frz_go ? " [FREEZE]" : "");
    if(dg_int) $display("[c3 dbg] %0t interrupt %02h", $time, dg_ivec);
    if(frz_go && cf[27]) $display("[c3 dbg] %0t store watch FREEZE: the store at %h (EIP %h) into %h, data %h", $time, f_lin, dg_from, dg_ca, dg_sd);
end
// synthesis translate_on
endmodule
