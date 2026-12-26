// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// cpu_core3: core 3, a new 8-stage x86 core for 75 MHz (docs/CORE3_PIPELINE.md; build log docs/CORE3_BUILD.md).
// The same ports as cpu_core2 (selected with `define CORE3 in hw/rtl/top/pc_soc.v) and the same testbench hooks:
// eip (the next instruction's EIP), r[], sel[], sd[], rt_valid, rt_eflags, sb_flt.
//
//   F  -> D1 -> D2 -> [micro-op queue, 4] -> A1 -> A2 -> M -> E -> W
//   c3_fetch  c3_decode                     c3_agu  c3_dmem   c3_exec  c3_commit      (c3_regs: architectural state)
//
// Stage control (section 3): every stage's own(k) is a function of its registers; hold(k) = own(k) || (stage k+1
// valid && hold(k+1)), so a bubble ahead is filled. The chain runs W -> A1 only; the micro-op queue between D2 and
// A1 breaks it (D2 stops on the queue's registered count). The restart (`flush`) is a register in W.
// The memory unit is core 3's own (c3_mem: registered checks; cpu_icache as a block), not core 2's cpu_memory.
`ifdef C3_FPCLK
`timescale 1ns/1ps
`endif
`include "c3_defs.vh"
`include "c3_jit.vh"
module cpu_core3(
    input               clk,
    input               clk_fpu,            // (step 5) the x87 FPU's clock (its own domain: c3_fpu)
    input               rst_n,
    input               interrupt_do,
    input   [7:0]       interrupt_vector,
    output              interrupt_done,
    output              shutdown,
`ifdef PROFILE_WHY
    output      [4:0]   dbg_why,            // (PROFILE_WHY) c3_why's code for the cycle
`endif
    output      [31:0]  dbg_linear_ip,
    output              dbg_if,
    output              dbg_user,
    output      [255:0] dbg_regs,
    output      [2559:0] dbg_extra,
    output      [31:0]  dbg_ss_base,
    output      [15:0]  dbg_cs,
    output      [31:0]  dbg_cr3,
    output              dbg_cr0_pg,
    output      [31:0]  avm_address,
    output      [31:0]  avm_writedata,
    output      [3:0]   avm_byteenable,
    output      [2:0]   avm_burstcount,
    output              avm_write,
    output              avm_read,
    input               avm_waitrequest,
    input               avm_readdatavalid,
    input       [31:0]  avm_readdata,
    input               avm_line_v,         // (line) the whole line of this read, before its beats
    input       [127:0] avm_line,
    input               snp_v,              // (snoop) a DMA write went to memory: c3_mem
    input       [31:0]  snp_a,
    output              snp_busy,
    output              fpu_irq13,
    output  [15:0]      avalon_io_address,
    output  [3:0]       avalon_io_byteenable,
    output              avalon_io_read,
    input               avalon_io_readdatavalid,
    input   [31:0]      avalon_io_readdata,
    output              avalon_io_write,
    output  [31:0]      avalon_io_writedata,
    input               avalon_io_waitrequest
`ifdef DEBUG_SNAP
    ,
    input       [63:0]  dbg_cfg,            // (DEBUG_SNAP) c3_dbg's run-time freeze rule, from the host
    input               dbg_tr_clk,         // ... its commit trail's read port (dbg_snap's clock)
    input       [10:0]  dbg_tr_ra,
    output      [107:0] dbg_tr_q,
    output      [10:0]  dbg_tr_wp
`endif
);
//==============================================================================================================
// architectural state and the testbench's names
//==============================================================================================================
wire [511:0] gpr;
wire [95:0]  sels;
wire [383:0] descs;
wire [31:0]  eflags;
wire [31:0]  r   [0:7];
wire [15:0]  sel [0:5];
wire [63:0]  sd  [0:5];
wire [31:0]  sbs [0:5];
genvar g;
generate for(g = 0; g < 8; g = g + 1) begin : t_r assign r[g] = gpr[g*32 +: 32]; end endgenerate
generate for(g = 0; g < 6; g = g + 1) begin : t_s
    assign sel[g] = sels[g*16 +: 16]; assign sd[g] = descs[g*64 +: 64];
    assign sbs[g] = { descs[g*64+56 +: 8], descs[g*64+16 +: 24] };
end endgenerate
wire [191:0] sbase = { sbs[5], sbs[4], sbs[3], sbs[2], sbs[1], sbs[0] };
wire [31:0]  eip, cr0, cr2, cr3, gdtr_base, idtr_base, rs_eip;
wire         rs_dfw, w_df;                  // (desk1) DF after E's redirect (c3_commit)
wire [15:0]  gdtr_limit, idtr_limit;
wire         halted, rt, flush, tlbflushall;
wire         rt_valid  = rt;
wire [31:0]  rt_eflags = eflags;
wire         sb_flt    = 1'b0;          // (core 2's hook: a buffered store's late fault - core 3 has none in step 1)

//==============================================================================================================
// memory unit
//==============================================================================================================
wire        mp_ucw;     // (vga)
wire        mp_req, mp_wr, mp_rmw, mp_sys, mp_trmw, mp_tsys, mp_acc, mp_ld_done, mp_ld_slow, dcache_busy;
// ---- build step 3 (memory side): paging, self-modifying code ----
wire [19:0] mp_pa2, wl_pg, wl_pg2, w_spa, w_spa2, wk_pa, wk_pa2;
wire        wl_ok, wl_smc, st_smc, wk_req, wk_wr, wk_code, wk_two, wk_done, wk_flt, tlbinv, cacheinv, smc_rs, blk_w;
wire        ev_go, ev_pend, ev_herr, ev_soft, ev_intn, ubr_go, ubr_t, tr32;
wire [9:0]  ubr_a, rsu_a;
wire        rsu, rsu_now, w_sys;
wire [5:0]  segnull;
wire [31:0] dr0, dr1, dr2, dr3, dr6, dr7;
`ifdef CPU586
wire [63:0] tsc;                            // (CPU586) the time-stamp counter, CR4.TSD (c3_commit)
wire        cr4_tsd;
`endif
wire        int_ack;
wire [15:0] ldtr_sel, tr_sel, ldt_limit, tr_limit;
wire [31:0] ldt_base, tr_base;
wire [7:0]  ev_vec;
wire [31:0] ev_ret;
wire [15:0] ev_err;
wire [31:0] wk_lin, wk_cr2, tlbinv_a;
wire [2:0]  wk_err;
wire        e_go, e_st, sq_push;
wire [`UW-1:0] e_u;
wire [31:0] e_lin;
wire [2:0]  sq_n;
wire [1:0]  cpl;
wire        cpl3 = cpl == 2'd3;
// ---- end step 3 ----
wire [31:0] mp_addr, mp_wdata, mp_la, mp_sa, mp_tla;
wire [3:0]  mp_len, mp_la_len, mp_sa_len;
wire [63:0] mp_ld_data;
wire [171:0] pf_data;
// (step 4) the front end's own restart (D2: a prediction mark not at an instruction's end) and BTB training (W)
wire        fe_rs, bt_v, bt_tk, fe_bad, fe_call, fe_ret, ph_v, ph_tk;
wire [5:0]  gh_e, gh_d, ph_gh;           // (cyc) taken-jump history; PHT training
wire [9:0]  ph_nx;
wire [31:0] fe_eip, bt_nxt, bt_tgt, fe_nxt;
wire [2:0]  ras_sp;
wire [1:0]  bt_typ;
wire        f_rs  = flush || fe_rs;
wire [31:0] f_eip = flush ? rs_eip : fe_eip;
wire        pf_empty, pf_accept, code_idle;
// (C3_JITTER) the bus: waitrequest raised (and the request hidden from the slave) at random; INTR seen later
`C3_JIT(j_bus, jit_bus, 13, clk)
`C3_JIT(j_irq, jit_irq, 14, clk)
wire        m_awr, m_ard;
`ifdef C3_JITTER
// (C3_JITTER) j_bus only delays the start of a request: one the slave has seen and held off (waitrequest) stays
// asserted as Avalon requires (a master must not drop a request the slave is holding), and a write burst's
// later beats are not held back either (allowed, but no master here does it)
reg         b_seen;
reg  [2:0]  b_wl;
always @(posedge clk) begin
    b_seen <= rst_n && (avm_write || avm_read) && avm_waitrequest;
    if(!rst_n) b_wl <= 3'd0;
    else if(avm_write && ~avm_waitrequest) b_wl <= b_wl != 3'd0 ? b_wl - 3'd1 : avm_burstcount - 3'd1;
end
wire        j_bg = j_bus && ~b_seen && b_wl == 3'd0;
`else
wire        j_bg = 1'b0;
`endif
assign      avm_write = m_awr && ~j_bg;
assign      avm_read  = m_ard && ~j_bg;
`ifdef DEBUG_SNAP
wire [31:0]  dg_dc;                         // (snapshot) c3_decode's D1 / D2 state
wire [95:0]  dg_mst;                        // (snapshot) c3_mem's, c3_dmem's, W's, c3_fpu's state for c3_dbg
wire [63:0]  dg_fx;                         // (snapshot) c3_mem's fetch limit / address
wire [31:0]  dg_sq, dg_wst;
wire [127:0] dg_fp;
`endif
`ifdef PROFILE_WHY
wire [1:0]  why_m;
wire        why_c, why_cf, why_ld, why_sl, why_p2;
wire [3:0]  wwy;
`endif
c3_mem mem(
`ifdef DEBUG_SNAP
    .dg_mst(dg_mst), .dg_fx(dg_fx),
`endif
    
`ifdef PROFILE_WHY
    .why_m(why_m), .why_c(why_c),
`endif
    .clk(clk), .rst_n(rst_n), .cr0(cr0), .cr3(cr3), .cpl3(cpl3), .flush(flush),
    .req(mp_req), .wr(mp_wr), .addr(mp_addr), .len(mp_len), .wdata(mp_wdata), .rmw(mp_rmw), .sys(mp_sys), .tla(mp_tla), .trmw(mp_trmw), .tsys(mp_tsys), .ucw(mp_ucw), .wl_sys(e_u[`U_SYS]), .wk_sys(w_sys), .pa2(mp_pa2),
    .acc(mp_acc), .ld_done(mp_ld_done), .ld_slow(mp_ld_slow), .ld_data(mp_ld_data), .busy(dcache_busy),
    .wl_sel(e_st), .wl_go(e_go), .wl_lin(e_lin), .wl_len(e_u[`U_MLEN]), .wl_nxt(e_u[`U_NXT]),
    .wl_ok(wl_ok), .wl_pg(wl_pg), .wl_pg2(wl_pg2), .wl_smc(wl_smc), .st_smc(st_smc),
    .wk_req(wk_req), .wk_wr(wk_wr), .wk_code(wk_code), .wk_two(wk_two), .wk_lin(wk_lin),
    .wk_done(wk_done), .wk_flt(wk_flt), .wk_cr2(wk_cr2), .wk_err(wk_err), .wk_pa(wk_pa), .wk_pa2(wk_pa2),
    .tlb_flush(tlbflushall), .tlb_inv(tlbinv), .tlb_inv_a(tlbinv_a), .cache_inv(cacheinv), .smc_rs(smc_rs), .sq_empty(sq_n == 3'd0), .st_push(sq_push), .st_pg(w_spa), .st_pg2(w_spa2),
    .pr_reset(f_rs), .prefetch_eip(f_eip), .cs_cache(sd[1]),
    .bt_v(bt_v), .bt_tk(bt_tk), .bt_typ(bt_typ), .bt_nxt(bt_nxt), .bt_tgt(bt_tgt), .bt_clr(fe_bad && ~flush), .ras_push(fe_call && ~flush), .ras_sp(ras_sp), .ras_eip(fe_nxt), .gh_rs(flush ? gh_e : gh_d), .ph_v(ph_v), .ph_tk(ph_tk), .ph_nx(ph_nx), .ph_gh(ph_gh),
    .pf_accept(pf_accept), .pf_data(pf_data), .pf_empty(pf_empty),
    .avm_address(avm_address), .avm_writedata(avm_writedata), .avm_byteenable(avm_byteenable), .avm_burstcount(avm_burstcount),
    .avm_write(m_awr), .avm_read(m_ard), .avm_waitrequest(avm_waitrequest || j_bg), .avm_readdatavalid(avm_readdatavalid),
    .avm_readdata(avm_readdata), .avm_line_v(avm_line_v), .avm_line(avm_line),
    .snp_v(snp_v), .snp_a(snp_a), .snp_busy(snp_busy)
);

//==============================================================================================================
// stages
//==============================================================================================================
wire        own_a1, own_a2, own_m, own_e, own_w;
wire        a1_v, a2_v, m_v, e_v, w_v;
wire        hold_w  = own_w || blk_w;
wire        hold_e  = own_e  || (w_v  && hold_w);
wire        hold_m  = own_m  || (e_v  && hold_e);
wire        hold_a2 = own_a2 || (m_v  && hold_m);
wire        hold_a1 = own_a1 || (a2_v && hold_a2);

// (step 5) the FPU's clock: clk_fpu; a simulation may give it its own period with C3_FPCLK (half period, in the
// testbench's time units) to run the crossing at an unrelated ratio
// (FPU redesign, docs/CORE3_FPU.md) core 3's FPU (fpu3) runs on the CPU's clock; FPU_OLD: fpu.v in its own domain
`ifdef C3_FPCLK
reg         fclk = 1'b0;
always #(`C3_FPCLK) fclk = ~fclk;
`elsif FPU_OLD
wire        fclk = clk_fpu;
`else
wire        fclk = clk;
`endif

// F
wire [95:0] win;
wire [23:0] wme;
wire [11:0] wmk;
wire        w0px;                           // (85 MHz timing) the window's byte 0 is a prefix byte
wire        wst, tq2_pop, tqf, mka, tqp;
wire [1:0]  me_fsh;                     // (cyc) the adjacent store-to-load case: the load's offset in the data
wire [31:0] tq1_eip, tq2_eip;
wire [25:0] tq1_hi1;
wire [5:0]  fcnt;
wire        fend, fpf;
wire [3:0]  consume;
c3_fetch fetch(.clk(clk), .rst_n(rst_n), .flush(f_rs), .pf_data(pf_data), .pf_empty(pf_empty), .pf_accept(pf_accept),
               .consume(consume), .win(win), .wme(wme), .wmk(wmk), .w0px(w0px), .wst(wst), .tqf(tqf), .mka(mka), .tqp(tqp), .cnt(fcnt), .fend(fend), .fpf(fpf),
               .tq1_eip(tq1_eip), .tq1_hi1(tq1_hi1), .tq2_eip(tq2_eip), .tq2_pop(tq2_pop));

// D1 / D2 / queue
wire [`UW-1:0] q_head;
wire        q_any, q_pop, d_idle;
c3_decode dec(.clk(clk), .rst_n(rst_n), .flush(flush), .win(win), .wme(wme), .wmk(wmk), .w0px(w0px), .wst(wst), .tqf(tqf), .mka(mka), .tqp(tqp), .tq1_eip(tq1_eip), .tq1_hi1(tq1_hi1),
              .tq2_eip(tq2_eip), .tq2_pop(tq2_pop), .fe_rs(fe_rs), .dg_dc(dg_dc), .fe_eip(fe_eip), .fe_bad(fe_bad), .fe_call(fe_call), .fe_nxt(fe_nxt), .fe_ret(fe_ret), .ras_sp(ras_sp), .gh_e(gh_e), .gh_d(gh_d), .cnt(fcnt), .fend(fend), .fpf(fpf), .ev_go(ev_go), .ev_vec(ev_vec), .ev_ret(ev_ret), .ev_err(ev_err), .ev_herr(ev_herr),
              .ubr_go(ubr_go), .ubr_t(ubr_t), .ubr_a(ubr_a), .rsu(rsu), .rsu_a(rsu_a), .consume(consume), .rs_eip(rs_eip),
              .code32(descs[64+54]), .stack32(descs[128+54]), .pe(cr0[0]), .cr0(cr0), .cr2(cr2), .cr3(cr3), .gdtr_base(gdtr_base),
              .sbase(sbase), .sels(sels), .halted(halted), .df(rs_dfw ? w_df : eflags[10]), .vm(eflags[17]), .cpl(cpl), .iopl(eflags[13:12]), .tr_base(tr_base), .drs({ dr7, dr6, dr3, dr2, dr1, dr0 }), .ldtr_sel(ldtr_sel), .tr_sel(tr_sel),
`ifdef CPU586
              .tsc(tsc), .cr4_tsd(cr4_tsd),
`endif
              .gdtr_limit(gdtr_limit), .idtr_limit(idtr_limit), .idtr_base(idtr_base),
              .q_pop(q_pop), .q_head(q_head), .q_any(q_any), .d_idle(d_idle));

// A1
wire [`SW-1:0] s_a2, s_m, s_e, s_w;
wire        wr_en, sp_en, fl_en, sg_en, ckpt, undo;
wire [3:0]  wr_idx, sp_idx;
wire [2:0]  sg_idx;
wire [31:0] wr_val, sp_val, fl_val;
wire [`UW-1:0] a1_u;
wire [31:0] a1_lin, a1_res, a1_spv, a1_va, a1_vb;
wire        a1_rok;
c3_agu agu(
`ifdef PROFILE_WHY
           .why_p2(why_p2),
`endif
           .clk(clk), .rst_n(rst_n), .flush(flush), .q_head(q_head), .q_any(q_any), .q_pop(q_pop),
           .hold_a1(hold_a1), .hold_a2(hold_a2), .hold_m(hold_m), .hold_e(hold_e), .hold_w(hold_w), .own_a1(own_a1), .a1_v(a1_v),
           .gpr(gpr), .wr_en(wr_en), .wr_idx(wr_idx), .wr_val(wr_val), .sp_en(sp_en), .sp_idx(sp_idx), .sp_val(sp_val),
           .s_a2(s_a2), .s_m(s_m), .s_e(s_e), .s_w(s_w),
           .a1_u(a1_u), .o_lin(a1_lin), .o_res(a1_res), .o_rok(a1_rok), .o_spv(a1_spv), .o_va(a1_va), .o_vb(a1_vb));
wire        a1_go = a1_v && ~hold_a1 && ~flush;

// A2 / M / store queue
wire        w_sdok;                        // (step 5)
wire        sq_fill, sq_fskip, sq_pend;    // (step 5: x87 store data into the store queue's pending entries)
wire [31:0] sq_fdat;
wire        w_out;                  // (vgaout) W holds an OUT
wire        w_st, e_wait, m_go, me_pend, me_use, me_have, me_slow, e_slow, m_rok, me_fe, me_ff;
wire [37:0] w_sc, e_sc, m_sc;
wire [31:0] w_lin, w_sd, m_lin, m_res, m_spv, me_va, me_vb;
wire [2:0]  w_slen;
wire [`UW-1:0] m_u;
wire [63:0] me_data;
c3_dmem dmem(
`ifdef PROFILE_WHY
             .why_cf(why_cf),
`endif
`ifdef DEBUG_SNAP
             .dg_sq(dg_sq),
`endif
             .clk(clk), .rst_n(rst_n), .flush(flush),
             .a1_go(a1_go), .a1_u(a1_u), .a1_lin(a1_lin), .a1_res(a1_res), .a1_spv(a1_spv), .a1_va(a1_va), .a1_vb(a1_vb), .a1_rok(a1_rok),
             .hold_a2(hold_a2), .hold_m(hold_m), .hold_e(hold_e), .e_vv(e_v), .own_a2(own_a2), .own_m(own_m), .a2_v(a2_v), .m_v(m_v), .s_a2(s_a2), .s_m(s_m),
             .s_w(s_w), .w_st(w_st), .w_sc(w_sc), .w_lin(w_lin), .w_sd(w_sd), .w_sdok(w_sdok), .sq_fill(sq_fill), .sq_fskip(sq_fskip), .sq_fdat(sq_fdat), .sq_pend(sq_pend), .w_slen(w_slen), .sq_push(sq_push), .w_spa(w_spa), .w_spa2(w_spa2),
             .e_st(e_st), .io_ew(w_out || (e_v && e_u[`U_CLS] == `C_OUT)), .e_sc(e_sc), .e_wait(e_wait),
             .m_go(m_go), .m_u(m_u), .m_lin(m_lin), .m_res(m_res), .m_spv(m_spv), .m_rok(m_rok), .me_va(me_va), .me_vb(me_vb), .m_sc(m_sc),
             .me_pend(me_pend), .me_use(me_use), .me_have(me_have), .me_slow(me_slow), .me_fe(me_fe), .me_ff(me_ff), .me_fsh(me_fsh), .me_data(me_data), .sq_n(sq_n), .descs(descs), .pe(cr0[0]), .vm(eflags[17]), .e_lim(e_lim), .e_lss(e_lss),
             .mp_req(mp_req), .mp_wr(mp_wr), .mp_addr(mp_addr), .mp_len(mp_len), .mp_wdata(mp_wdata), .mp_pa2(mp_pa2), .mp_rmw(mp_rmw), .mp_sys(mp_sys), .mp_tla(mp_tla), .mp_trmw(mp_trmw), .mp_tsys(mp_tsys),
             .mp_la(mp_la), .mp_la_len(mp_la_len), .mp_sa(mp_sa), .mp_sa_len(mp_sa_len),
             .mp_ucw(mp_ucw), .mp_acc(mp_acc), .mp_ld_done(mp_ld_done), .mp_ld_slow(mp_ld_slow), .mp_ld_data(mp_ld_data));

// E
wire        x_taken, x_exc, x_rd;
wire [31:0] x_rdt;
wire [25:0] x_ev;
wire        x_nost;
wire        e_lim, e_lss;                  // (seglim) E's access is outside its segment
wire [31:0] ef_ck;
wire [31:0] e_spv, x_res, x_sd, x_tgt, x_x;
wire [31:0] x_fl;
wire [15:0] x_y;
wire [63:0] x_ld;
c3_exec exec(
`ifdef PROFILE_WHY
             .why_ld(why_ld), .why_sl(why_sl),
`endif
             .clk(clk), .rst_n(rst_n), .flush(flush),
             .m_go(m_go), .m_u(m_u), .m_lin(m_lin), .m_res(m_res), .m_spv(m_spv), .me_va(me_va), .me_vb(me_vb), .m_rok(m_rok), .m_sc(m_sc),
             .me_pend(me_pend), .me_use(me_use), .me_have(me_have), .me_data(me_data), .me_slow(me_slow), .me_fe(me_fe), .me_ff(me_ff), .me_fsh(me_fsh), .w_sd(w_sd),
             .hold_e(hold_e), .own_e(own_e), .e_v(e_v), .e_go(e_go), .s_e(s_e), .e_st(e_st), .e_sc(e_sc), .e_wait(e_wait),
             .s_w(s_w), .mp_ld_done(mp_ld_done), .mp_ld_data(mp_ld_data), .mp_ld_slow(mp_ld_slow), .e_slow(e_slow), .gh_e(gh_e), .ph_v(ph_v), .ph_tk(ph_tk), .ph_nx(ph_nx), .ph_gh(ph_gh),
             .e_u(e_u), .e_lin(e_lin), .e_spv(e_spv), .x_res(x_res), .x_sd(x_sd), .x_fl(x_fl), .x_taken(x_taken), .x_tgt(x_tgt), .x_rd(x_rd), .x_rdt(x_rdt),
             .x_x(x_x), .x_y(x_y), .x_ld(x_ld), .x_exc(x_exc), .x_ev(x_ev), .x_nost(x_nost), .rsu_now(rsu_now), .ef_cm(eflags), .idtr_limit(idtr_limit), .cpl(cpl), .gdtr_base(gdtr_base), .ldt_base(ldt_base), .tr_base(tr_base),
`ifdef CPU586
             .cr4_tsd(cr4_tsd),
`endif
             .gdtr_limit(gdtr_limit), .ldt_limit(ldt_limit), .tr_limit(tr_limit), .tr_sel(tr_sel), .tr32(tr32), .ev_soft(ev_soft), .ev_intn(ev_intn), .undo(undo), .ef_ck(ef_ck));

// W
`ifdef DEBUG_SNAP
wire        dg_exc, dg_soft, dg_evp, dg_xfer, dg_int;      // (the debug snapshot's event records: c3_dbg)
wire [7:0]  dg_vec, dg_ivec;
wire [15:0] dg_err;
wire [31:0] dg_cr2, dg_from, dg_fbase, dg_to, dg_iret;
wire        dg_cm;
wire [7:0]  dg_cf;
wire [31:0] dg_cv, dg_ca, dg_sd;
wire        dg_rv;
wire [9:0]  dg_rf;
wire [31:0] dg_re, dg_rx;
`endif
wire [15:0] sg_sel;
wire [63:0] sg_desc;
c3_commit commit(
`ifdef PROFILE_WHY
                 .wwy(wwy), .sq_pnd0(sq_pend),
`endif
                 .clk(clk), .rst_n(rst_n),
                 .e_go(e_go), .e_u(e_u), .x_res(x_res), .x_sd(x_sd), .x_tgt(x_tgt), .x_x(x_x), .e_lin(e_lin), .e_spv(e_spv),
                 .x_fl(x_fl), .x_taken(x_taken), .x_rd(x_rd), .x_rdt(x_rdt), .x_exc(x_exc), .x_lim(e_lim), .x_lss(e_lss),
                 .bt_v(bt_v), .bt_tk(bt_tk), .bt_typ(bt_typ), .bt_nxt(bt_nxt), .bt_tgt(bt_tgt), .x_ev(x_ev), .x_nost(x_nost), .x_y(x_y), .x_ld(x_ld), .e_sc(e_sc), .e_slow(e_slow),
                 .own_w(own_w), .ckpt(ckpt), .undo(undo), .rsu_now(rsu_now), .w_sys(w_sys), .rsu(rsu), .rsu_a(rsu_a), .blk_w(blk_w), .w_v(w_v), .s_w(s_w),
                 .sq_n(sq_n), .w_st(w_st), .w_out(w_out), .w_sc(w_sc), .w_lin(w_lin), .w_sd(w_sd), .w_slen(w_slen), .sq_push(sq_push),
                 .descs(descs), .eax(gpr[31:0]),
                 .wr_en(wr_en), .wr_idx(wr_idx), .wr_val(wr_val), .sp_en(sp_en), .sp_idx(sp_idx), .sp_val(sp_val), .fl_en(fl_en), .fl_val(fl_val),
                 .sg_en(sg_en), .sg_idx(sg_idx), .sg_sel(sg_sel), .sg_desc(sg_desc),
                 .eip(eip), .cr0(cr0), .cr2(cr2), .cr3(cr3), .gdtr_base(gdtr_base), .idtr_base(idtr_base),
                 .gdtr_limit(gdtr_limit), .idtr_limit(idtr_limit), .halted(halted), .rt(rt), .flush(flush), .rs_eip(rs_eip), .rs_dfw(rs_dfw), .w_df(w_df),
                 .tlbflushall(tlbflushall),
                 .wl_ok(wl_ok), .wl_pg(wl_pg), .wl_pg2(wl_pg2), .wl_smc(wl_smc), .st_smc(st_smc), .w_spa(w_spa), .w_spa2(w_spa2),
                 .wk_req(wk_req), .wk_wr(wk_wr), .wk_code(wk_code), .wk_two(wk_two), .wk_lin(wk_lin),
                 .wk_done(wk_done), .wk_flt(wk_flt), .wk_cr2(wk_cr2), .wk_err(wk_err), .wk_pa(wk_pa), .wk_pa2(wk_pa2),
                 .tlbinv(tlbinv), .cacheinv(cacheinv), .tlbinv_a(tlbinv_a), .smc_rs(smc_rs),
                 .ev_go(ev_go), .ev_pend(ev_pend), .ev_vec(ev_vec), .ev_err(ev_err), .ev_herr(ev_herr), .ev_soft(ev_soft), .ev_intn(ev_intn), .ev_ret(ev_ret),
                 .int_do(interrupt_do && ~j_irq), .int_vec(interrupt_vector), .int_ack(int_ack), .ef_if(eflags[9]),
                 .ubr_go(ubr_go), .ubr_t(ubr_t), .ubr_a(ubr_a), .cpl(cpl), .ldtr_sel(ldtr_sel), .tr_sel(tr_sel), .ldt_base(ldt_base),
                 .tr_base(tr_base), .ldt_limit(ldt_limit), .tr_limit(tr_limit), .tr32(tr32), .sels(sels), .segnull(segnull), .dr0(dr0), .dr1(dr1), .dr2(dr2), .dr3(dr3), .dr6(dr6), .dr7(dr7),
`ifdef CPU586
                 .tsc(tsc), .cr4_tsd(cr4_tsd),
`endif
                 .dcache_busy(dcache_busy),
                 .avalon_io_address(avalon_io_address), .avalon_io_byteenable(avalon_io_byteenable), .avalon_io_read(avalon_io_read),
                 .avalon_io_readdatavalid(avalon_io_readdatavalid), .avalon_io_readdata(avalon_io_readdata),
                 .avalon_io_write(avalon_io_write), .avalon_io_writedata(avalon_io_writedata), .avalon_io_waitrequest(avalon_io_waitrequest),
                 .clk_fpu(fclk), .fpu_irq13(fpu_irq13), .w_sdok(w_sdok),
                 .sq_fill(sq_fill), .sq_fskip(sq_fskip), .sq_fdat(sq_fdat), .sq_pend(sq_pend)
`ifdef DEBUG_SNAP
                 , .dg_exc(dg_exc), .dg_soft(dg_soft), .dg_evp(dg_evp), .dg_vec(dg_vec), .dg_err(dg_err), .dg_cr2(dg_cr2),
                 .dg_xfer(dg_xfer), .dg_from(dg_from), .dg_fbase(dg_fbase), .dg_to(dg_to), .dg_int(dg_int), .dg_ivec(dg_ivec), .dg_iret(dg_iret),
                 .dg_cm(dg_cm), .dg_cf(dg_cf), .dg_cv(dg_cv), .dg_ca(dg_ca), .dg_sd(dg_sd),
                 .dg_rv(dg_rv), .dg_rf(dg_rf), .dg_re(dg_re), .dg_rx(dg_rx), .dg_wst(dg_wst), .dg_fp(dg_fp)
`endif
                 );

c3_regs regs(.clk(clk), .rst_n(rst_n), .wr_en(wr_en), .wr_idx(wr_idx), .wr_val(wr_val), .sp_en(sp_en), .sp_idx(sp_idx), .sp_val(sp_val),
             .fl_en(fl_en), .fl_val(fl_val), .ckpt(ckpt), .undo(undo), .segnull(segnull), .sg_en(sg_en), .sg_idx(sg_idx), .sg_sel(sg_sel),
             .sg_desc(sg_desc), .gpr(gpr), .sels(sels), .descs(descs), .eflags(eflags), .ef_ck(ef_ck));

`ifdef PROFILE_WHY
c3_why whyi(.clk(clk), .rst_n(rst_n), .flush(flush), .fe_rs(fe_rs), .halted(halted),
            .hold_a1(hold_a1), .hold_a2(hold_a2), .hold_m(hold_m), .hold_e(hold_e),
            .a1_v(a1_v), .a2_v(a2_v), .m_v(m_v), .e_v(e_v), .w_v(w_v),
            .own_a1(own_a1), .own_a2(own_a2), .own_m(own_m), .own_e(own_e), .own_w(own_w),
            .q_any(q_any), .fcnt(fcnt), .mispred(e_go && x_rd && ~e_slow && ~e_lim), .e_ldw(why_ld), .e_slw(why_sl), .m_cf(why_cf), .a1_ph2(why_p2),
            .sq_pend(sq_pend), .mst(why_m), .cmiss(why_c), .wwy(wwy), .why(dbg_why));
// synthesis translate_off
always @(posedge clk) whyi.dump <= avalon_io_write && ~avalon_io_waitrequest && avalon_io_address == 16'h0080;
// synthesis translate_on
`endif
assign code_idle = d_idle && ~a1_v && ~a2_v && ~m_v && ~e_v && ~w_v;

//==============================================================================================================
// outputs
//==============================================================================================================
assign interrupt_done = int_ack;
assign shutdown       = 1'b0;
assign dbg_linear_ip  = sbs[1] + eip;
assign dbg_if         = eflags[9];
assign dbg_user       = 1'b0;
assign dbg_regs       = gpr[255:0];
`ifdef DEBUG_SNAP
c3_dbg #(.TR_AW(11)) dbgr(.clk(clk), .rst_n(rst_n), .cfg(dbg_cfg), .dg_cm(dg_cm), .dg_cf(dg_cf), .dg_cv(dg_cv), .dg_ca(dg_ca), .dg_sd(dg_sd),
            .dg_rv(dg_rv), .dg_rf(dg_rf), .dg_re(dg_re), .dg_rx(dg_rx), .fe_rs(fe_rs && ~flush), .fe_k({ fe_bad, fe_call, fe_ret }), .fe_eip(fe_eip), .fe_nxt(fe_nxt),
            .tr_clk(dbg_tr_clk), .tr_ra(dbg_tr_ra), .tr_q(dbg_tr_q), .tr_wp(dbg_tr_wp), .dg_exc(dg_exc), .dg_soft(dg_soft), .dg_evp(dg_evp), .dg_xfer(dg_xfer), .dg_int(dg_int),
            .dg_vec(dg_vec), .dg_ivec(dg_ivec), .dg_err(dg_err), .dg_cr2(dg_cr2), .dg_from(dg_from), .dg_fbase(dg_fbase), .dg_to(dg_to), .dg_iret(dg_iret),
            .halted(halted), .int_do(interrupt_do), .int_vec(interrupt_vector), .gpr(gpr[255:0]), .sels(sels), .descs(descs), .eflags(eflags), .cr0(cr0), .cpl(cpl), .dbg_extra(dbg_extra),
            .dg_st({ dg_mst, dg_wst, dg_sq, dg_fp }), .dg_dc(dg_dc), .dg_fx(dg_fx));
`else
assign dbg_extra      = 2560'd0;
`endif
assign dbg_ss_base    = sbs[2];
assign dbg_cs         = sel[1];
assign dbg_cr3        = cr3;
assign dbg_cr0_pg     = cr0[31];

// synthesis translate_off
integer c3_quiet = 0;
always @(posedge clk) if(rst_n) begin
    c3_quiet <= rt ? 0 : c3_quiet + 1;
    if(c3_quiet == 20000 && ~halted) $display("[core3] %0t no instruction retired for 20000 cycles: eip %h | q %b a1 %b(own %b) a2 %b(own %b) m %b(own %b) e %b(own %b) w %b(own %b) sq %0d fcnt %0d",
        $time, eip, q_any, a1_v, own_a1, a2_v, own_a2, m_v, own_m, e_v, own_e, w_v, own_w, sq_n, fcnt);
end
// synthesis translate_on
wire _unused = &{ 1'b0, mp_la, mp_la_len, mp_sa, mp_sa_len, code_idle, ev_pend, ldtr_sel, cr2, idtr_base, 1'b0 };
endmodule
