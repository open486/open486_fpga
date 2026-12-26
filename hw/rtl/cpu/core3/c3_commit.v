// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_commit: stage W of core 3 (docs/CORE3_PIPELINE.md sections 7, 8): commit in order - registers, flags, ESP,
// stores into the store queue, system state (CR0 / CR2 / CR3, GDTR / IDTR, segment registers, IF), I/O (cpu_io),
// EIP and the retire record the lockstep trace reads.
// W waits only on registered conditions: a full store queue (its count), I/O (cpu_io's done captured into io_dn,
// committed the cycle after). The front-end restart (`flush`, a register): a taken branch fired by E (the cycle it
// enters W), or a serializing micro-op committed by W (from the next cycle, with the new state in place).
`include "c3_defs.vh"
module c3_commit(
    input               clk,
    input               rst_n,
    // E -> W
    input               e_go,
    input       [`UW-1:0] e_u,
    input       [31:0]  x_res, x_sd, x_tgt, x_x, e_lin, e_spv,
    input       [31:0]  x_fl,
    input               x_taken,
    input               x_rd,               // (step 4) E: the front end must restart at x_rdt (a mispredicted jump)
    input       [31:0]  x_rdt,
    output reg          bt_v,               // (step 4) a table jump committed: BTB training (registered)
    output reg          bt_tk,
    output reg  [1:0]   bt_typ,             // 0 conditional, 1 JMP, 2 CALL, 3 RET
    output reg  [31:0]  bt_nxt, bt_tgt,
    input               x_exc,
    input               x_lim, x_lss,       // (seglim) the access is outside its segment (#GP(0), SS: #SS(0))
    input       [25:0]  x_ev,               // (step 3) the exception: { trap, error code pushed, error code, vector }
    input               x_nost,             // (step 3) drop the store (an accessed bit already set)
    input       [15:0]  x_y,
    input       [63:0]  x_ld,
    input       [37:0]  e_sc,
    input               e_slow,             // (step 3 paging) E's load: translation not good
    // stage control
`ifdef PROFILE_WHY
    output      [3:0]   wwy,                // (PROFILE_WHY: c3_why) what commits / why W waits
    input               sq_pnd0,
`endif
    output              own_w,
    output              ckpt,               // (step 3) the register checkpoint (c3_regs): an instruction / string element ends
    output              undo,
    output              rsu_now,
    output              w_sys,              // (step 3) W's micro-op makes system (supervisor) accesses            // (step 3) E reloads its EFLAGS copy from the committed one
    output reg          rsu,                // (step 3) with flush: D2 restarts the routine at rsu_a
    output reg  [9:0]   rsu_a,               // (step 3) ... restored: a restart at the instruction's start
    output              blk_w,              // (step 3) W commits but E must not follow it this cycle (SMC restart)
    output reg          w_v,
    output      [`SW-1:0] s_w,
    // the store queue
    input       [2:0]   sq_n,
    output              w_st,
    output              w_out,              // (vga) W holds an OUT (a VGA-window load waits for it)
    output reg  [37:0]  w_sc,
    output reg  [31:0]  w_lin,
    output reg  [31:0]  w_sd,
    output      [2:0]   w_slen,
    output              sq_push,
    // architectural registers (c3_regs)
    input       [383:0] descs,
    input       [31:0]  eax,
    output              wr_en,
    output      [3:0]   wr_idx,
    output      [31:0]  wr_val,
    output              sp_en,
    output      [3:0]   sp_idx,
    output      [31:0]  sp_val,
    output              fl_en,
    output      [31:0]  fl_val,
    output              sg_en,
    output      [2:0]   sg_idx,
    output      [15:0]  sg_sel,
    output      [63:0]  sg_desc,
    // system state
    output reg  [31:0]  eip,
    output reg  [31:0]  cr0, cr2, cr3,
    output reg  [31:0]  gdtr_base, idtr_base,
    output reg  [15:0]  gdtr_limit, idtr_limit,
    output reg          halted,
    output reg          rt,                 // an instruction retired last cycle
    output reg          flush,              // restart the front end (and drop E and everything before it)
    output reg  [31:0]  rs_eip,
    output reg          rs_dfw,             // (desk1) the flush is E's redirect: DF after it is W's micro-op's (w_df) -
    output              w_df,               //  that micro-op (a predicted-taken STD / CLD) has not committed yet
    output reg          tlbflushall,
    // ---- build step 3 (memory side): paging and self-modifying code at W ----
    input               wl_ok,              // the store's translation (c3_mem, registered as it entered W)
    input       [19:0]  wl_pg, wl_pg2,
    input               wl_smc,             // ... it writes within 512 bytes after the next instruction
    input               st_smc,             // (alias) the store before wrote bytes already fetched: restart after this instruction
    output      [19:0]  w_spa, w_spa2,      // the store's physical page(s) for the queue
    output              wk_req,             // walk (c3_mem), level until wk_done
    output              wk_wr, wk_code, wk_two,
    output      [31:0]  wk_lin,
    input               wk_done, wk_flt,
    input       [31:0]  wk_cr2,
    input       [2:0]   wk_err,
    input       [19:0]  wk_pa, wk_pa2,
    output reg          tlbinv,             // INVLPG (registered)
    output reg          cacheinv,           // INVD / WBINVD (registered)
    output reg  [31:0]  tlbinv_a,
    output reg          smc_rs,             // the restart (flush) is after a store into fetched code
    // ---- build step 3 (events) ----
    output reg          ev_go,              // with flush: the front end starts the event's microcode (D2), not fetched code
    output reg          ev_pend,            // an event is being delivered (its micro-ops are the only ones in flight)
    output reg  [7:0]   ev_vec,
    output reg  [15:0]  ev_err,
    output reg          ev_herr,            // ... pushes an error code (protected mode)
    output reg          ev_soft,            // ... INT n / INT3 / INTO (the gate's DPL is checked)
    output reg          ev_intn,            // ... INT n (CD) only: IOPL-sensitive in V86 mode (INT3 / INTO are not, as a 486)
    output reg  [31:0]  ev_ret,             // ... the EIP it pushes
    input               int_do,             // (step 3) INTR from the PIC (its vector with it); int_ack: taken
    input       [7:0]   int_vec,
    output reg          int_ack,
    input               ef_if,              // EFLAGS.IF (committed)
    output reg          ubr_go,             // a microcode branch committed (D2 goes on): taken -> at ubr_a
    output reg          ubr_t,
    output reg  [9:0]   ubr_a,
    output reg  [1:0]   cpl,                // the current privilege level (CS's, 3 in V86 mode, 0 in real mode)
    output reg  [15:0]  ldtr_sel, tr_sel,
    output reg  [31:0]  ldt_base, tr_base,
    output reg  [15:0]  ldt_limit, tr_limit,
    output reg          tr32,
    output reg  [31:0]  dr0, dr1, dr2, dr3, dr6, dr7,   // (step 3) the debug registers (stored, as core 2)
    input       [95:0]  sels,
    output      [5:0]   segnull,            // (step 3) these segment registers become null (an outer return)
`ifdef CPU586
    output reg  [63:0]  tsc,                // (CPU586) the time-stamp counter (D2 reads it: RDTSC / RDMSR 10h)
    output reg          cr4_tsd,            // (CPU586) CR4.TSD (CR4's only bit)
`endif
    // ---- end step 3 ----
    // I/O
    input               dcache_busy,
    output      [15:0]  avalon_io_address,
    output      [3:0]   avalon_io_byteenable,
    output              avalon_io_read,
    input               avalon_io_readdatavalid,
    input       [31:0]  avalon_io_readdata,
    output              avalon_io_write,
    output      [31:0]  avalon_io_writedata,
    input               avalon_io_waitrequest,
    // ---- build step 5: x87 (c3_fpu) ----
    input               clk_fpu,
    output              fpu_irq13,
    output              w_sdok,             // W's store data is valid (an x87 store piece's: never - pushed pending)
    output              sq_fill,            // a pending store-queue entry's data (from the FPU)
    output              sq_fskip,
    output      [31:0]  sq_fdat,
    input               sq_pend
`ifdef DEBUG_SNAP
    ,
    // (DEBUG_SNAP: c3_dbg's event records, registered here from W's signals - one cycle after the event)
    output reg          dg_exc,             // an exception / INT n reached W (w_flt)
    output reg          dg_soft,            // ... INT n / INT3 / INTO (not a fault)
    output reg          dg_evp,             // ... while an event was being delivered
    output reg  [7:0]   dg_vec,             // ... its vector (8: became a double fault)
    output reg  [15:0]  dg_err,             // ... its error code (the page fault's, or E's)
    output reg  [31:0]  dg_cr2,             // ... CR2 as the delivery sees it
    output reg          dg_xfer,            // a control transfer committed (a taken jump / branch, a far transfer)
    output reg  [31:0]  dg_from,            // the instruction's offset (dg_exc: the faulting one's; an event's micro-op: its return EIP)
    output reg  [31:0]  dg_fbase,           // ... CS's base then
    output reg  [31:0]  dg_to,              // dg_xfer: the target offset (in the new CS after a far transfer)
    output reg          dg_int,             // an interrupt / single-step trap was taken
    output reg  [7:0]   dg_ivec,
    output reg  [31:0]  dg_iret,            // ... the EIP it returns to (offset)
    output reg          dg_cm,              // (commit trail) a micro-op committed (W's cmt)
    output reg  [7:0]   dg_cf,              // ... { register write, its index (4), ESP write, store, instruction end }
    output reg  [31:0]  dg_cv,              // ... the value: the register's, else ESP's, else the store's data
    output reg  [31:0]  dg_ca,              // ... its memory linear address (W's; meaningful for loads / stores)
    output reg  [31:0]  dg_sd,              // (gdifix) ... a store's data (also for PUSH / CALL, whose dg_cv is ESP)
    output reg          dg_rv,              // (trail, winfix) a W restart (flush) or a non-jump micro-op with PT left E
    output reg  [9:0]   dg_rf,              // ... { int / db / hlt event, E redirect, serializing, load walk, store
                                            //       restart, fault, E: PT, x_taken, e_slow, non-jump PT }
    output reg  [31:0]  dg_re,              // ... the restart EIP (non-jump PT alone: the predicted EIP, PTG)
    output reg  [31:0]  dg_rx,              // ... E's micro-op's NXT
    output reg  [31:0]  dg_wst,             // (snapshot) W's state (dword 61)
    output      [127:0] dg_fp               // ... c3_fpu's / c3_fpx's (dwords 56-59)
`endif
);
reg  [`UW-1:0] w_u;
wire        e_nrd  = e_slow || x_lim;       // E's load gave no value: no redirect from it
reg  [31:0] w_res, w_spv, w_tgt, w_x;
reg  [31:0] w_fl;
reg         w_taken, w_exc;
reg  [25:0] w_ev;
reg         w_nost;
reg  [15:0] w_y;
reg  [63:0] w_ld;
reg         io_dn;

wire [5:0]  cls   = w_u[`U_CLS];
wire [31:0] w_imm = w_u[`U_IMM];
wire        w_io  = cls == `C_OUT || cls == `C_IN;
assign w_out  = w_v && cls == `C_OUT;
assign w_st   = w_v && (w_u[`U_MEM] == `M_ST || w_u[`U_MEM] == `M_RMW) && ~w_nost;
// ---- build step 3 (memory side) ----
// A micro-op needs a walk at W: a load answered `slow` (TLB miss / permission / Dirty), a store whose translation
// (looked up as it entered W) is not good, or C_PFC (the code fetch stopped at a page it could not translate). W
// asks c3_mem when the store queue is empty (the walk must see every older store), holds until the registered
// `wk_done`, then: a fault -> stop (#PF delivery is microcode: build step 2 / 3); a load or C_PFC -> restart the
// instruction (the TLB now holds the page; nothing committed); a store -> commits with the walk's physical page(s)
// and the front end restarts after it (younger loads may have read a PTE / PDE the walk changed).
reg         w_slow, w_cross, wk_dn, wk_f;
reg  [19:0] wk_rpa, wk_rpa2;
wire        w_ldm   = w_u[`U_MEM] == `M_LD || w_u[`U_MEM] == `M_RMW;
wire        w_cpf   = cls == `C_PFC;
wire        w_lslow = w_slow && w_ldm;
wire        wk_need = w_v && (w_lslow || (w_st && ~wl_ok) || w_cpf);
wire        w_rs    = wk_need && wk_dn && ~wk_f && (w_lslow || w_cpf);
wire        w_smc   = w_st && wl_smc;
// a store that walked restarts what follows it (the walk may have set A / D bits that younger loads read already)
wire        w_srs0  = w_smc || (w_st && wk_dn);
// (step 3, the restart design) a store that needs this restart but is not where its instruction (string element) ends
// marks it pending (srs_p / smc_p): the restart comes when the instruction / element ends - after its LAST micro-op
// to NXT, after a string element back to the instruction (it decides again from the registers)
reg         srs_p, smc_p;
wire        st_late = st_smc && ~flush;   // (a restart in this cycle drops those bytes anyway)
wire        w_ck    = w_u[`U_LAST] || (w_taken && (cls == `C_STR || cls == `C_JCC)) || cls == `C_STR;
wire        w_srs   = (w_srs0 || srs_p || st_late) && w_ck;
wire        w_smcr  = (w_smc || smc_p || st_late) && w_ck;
assign wk_req  = wk_need && ~wk_dn && sq_n == 3'd0;
`ifdef CPU586
assign wk_wr   = w_st || (w_ldm && w_u[`U_SDB]);       // (CPU586) a write-intent load (CMPXCHG8B) walks as a write
`else
assign wk_wr   = w_st;
`endif
assign wk_code = w_cpf;
assign wk_two  = w_cross;
assign wk_lin  = w_lin;
assign w_sys   = w_u[`U_SYS];
assign w_spa   = wk_dn ? wk_rpa : wl_pg;
assign w_spa2  = wk_dn ? wk_rpa2 : wl_pg2;
// (step 3) INTR: taken where an instruction ends (registered request, IF after it, no STI / MOV SS shadow, not
// inside an event's delivery) - instead of going on, W starts the event with the next EIP; or wakes HLT
reg         int_r, int_sh;
wire        sh_set  = (cls == `C_FLAG && w_u[`U_OP] == `F_STI && ~ef_if) || (cls == `C_MOVSR && w_u[`U_SR] == 3'd2);
// (step 3) single-step: #DB (a trap) after an instruction that started with TF set (tf0); not after MOV SS / POP SS
// (its shadow), nor after an event's routine (it clears TF)
reg         tf0, intf, rsu_lv;
reg  [31:0] ev_rf;                      // (step 3) the start of the instruction an event came from                  // (intf: INT n's routine cleared TF - no trap after it, as QEMU)
wire        clrtf   = cls == `C_FLAG && (w_u[`U_OP] == `F_INT || w_u[`U_OP] == `F_EVF);
wire        db_tk   = cmt && w_end && tf0 && ~ev_pend && ~(cls == `C_MOVSR && w_u[`U_SR] == 3'd2) && ~intf && ~clrtf;
`ifdef C3_REPLAY
// (sim only: sim/pc_soc DIFF_REP, the differential replay of a core-2 record) the interrupts come from the record, not
// the PIC: taken at the end of instruction number rp_n (retires counted from the start of the run, as the retire
// records: rp_cnt), vector rp_vec - or, after a HLT that is instruction rp_n, out of the halt. The testbench sets rp_n /
// rp_vec (all ones: none due); the PIC's request is ignored.
reg  [63:0] rp_n;                                  // (no initial values: the testbench sets them)
reg  [7:0]  rp_vec;
reg  [63:0] rp_cnt = 64'd0;
wire        int_q  = rp_cnt + 64'd1 == rp_n;       // the instruction ending now is number rp_n
wire        int_qh = rp_cnt == rp_n;               // ... it ended (HLT)
wire [7:0]  int_qv = rp_vec;
// (the shadow: core 2 - and a 486 - takes an interrupt at the end of the instruction after STI / MOV SS / POP SS; core 3
// waits one more instruction (int_sh). The replay forces it where core 2 took it: sh_set alone, int_sh not asked)
wire        int_shq = 1'b0;
// A page-table entry's Accessed / Dirty bits are timing: a walk sets them, and core 3's TLB (128 entries) keeps a
// translation longer than core 2's (64), so after the OS clears A without INVLPG core 2 walks again and core 3 does not.
// The testbench gives core 2's EAX..EDI after the record's next three retires (rp_exp0..2, numbered rp_en0..2: the
// testbench sees a retire a cycle or two after W commits it, so with back-to-back commits the next one is not the first);
// a 32-bit load whose value differs from core 2's only in bits 6:5 (D, A) of a present PTE / PDE takes core 2's value
// (rp_fix), and the front end restarts after it (a younger micro-op may have taken the old value by the bypass). The
// testbench counts them.
reg  [255:0] rp_exp0, rp_exp1, rp_exp2;
reg  [63:0]  rp_en0, rp_en1, rp_en2;
wire [63:0]  rp_me  = rp_cnt + 64'd1;
wire         rp_hv  = rp_en0 == rp_me || rp_en1 == rp_me || rp_en2 == rp_me;
wire [255:0] rp_exp = rp_en0 == rp_me ? rp_exp0 : rp_en1 == rp_me ? rp_exp1 : rp_exp2;
wire [31:0]  rp_ev  = rp_exp[{ w_u[`U_RD][2:0], 5'd0 } +: 32];
wire         rp_fix = cmt && w_end && w_u[`U_WR] && ~w_u[`U_RD][3] && w_u[`U_MEM] == `M_LD && w_u[`U_SZ] == 2'd2 &&
                      rp_hv && w_res != rp_ev && ((w_res ^ rp_ev) & ~32'h60) == 32'd0 && rp_ev[0];
// Core 2 pushes the old ESP of an event's stack switch at the old stack's size: from a 16-bit SS, SP zero-extended
// (c2_uops.vh event step 21; a 486, QEMU and core 3 push all of ESP - tools/lockstep/directed/c2x_esp16.S, branch
// esp16). The replay follows core 2: EVP's `T5 <- ESP` (an event routine's microcoded MOV of ESP into T5) with SS
// 16-bit and ESP[31:16] not 0 keeps SP alone (rp_esp; W's result, so the bypass has it too). The testbench counts them.
wire         rp_esp_e = ev_pend && e_u[`U_MC] && e_u[`U_CLS] == `C_MOV && e_u[`U_WR] && e_u[`U_RD] == 4'd13 &&
                        e_u[`U_RBV] && e_u[`U_RB] == 4'd4 && e_u[`U_SZ] == 2'd2 && ~descs[128+54] && x_res[31:16] != 16'd0;
reg          rp_esp = 1'b0;
always @(posedge clk) if(e_go) rp_esp <= rp_esp_e;
`else
wire        int_q  = int_r, int_qh = int_r;
wire [7:0]  int_qv = int_vec;                 // (picack: the PIC's vector in the take cycle)
wire        int_shq = int_sh;
wire        rp_fix = 1'b0;
wire [31:0] rp_ev  = 32'd0;
wire        rp_esp_e = 1'b0;
`endif
wire        int_tk  = cmt && w_end && int_q && w_fl[9] && ~int_shq && ~ev_pend && ~sh_set && cls != `C_HLT && ~db_tk;
wire        int_hlt = halted && ~w_v && int_qh && ef_if && ~flush;
reg         w_hser, w_ubg;                  // (declared here: blk_w uses w_hser)
// (gate) and a serializing micro-op (w_hser: the front end restarts after it). D2 stops behind one, but if E also
// redirected it (a PT mark on it - a BTB alias - restarts the front end at its NXT when it enters W) and W then holds
// it (the FPU behind: an x87 instruction before a page marker), the restarted front end delivers the next instruction
// to E: it went into W as the serializing one committed, committed in the restart's cycle, and ran again after the
// restart (x87_sys seed 228, C3_BTB_STRESS + C3_JITTER: POP CX twice)
assign blk_w   = w_v && (w_srs || int_tk || db_tk || w_hser || rp_fix);
// (cyc) MOV to DS / ES / FS / GS: no restart - D2 waits behind it (serializing) and goes on when it commits (the
// fetched bytes do not depend on these; the micro-ops after it take the new base at D2)
// (and POPF: what the decode before it in D1 used - CPL, IOPL at CPL > 0, VM - it does not change; D2 reads DF after it)
// Decided as E's micro-op moves to W (registers): w_hser = a serializing micro-op that restarts, w_ubg = D2 goes on.
wire [5:0]  e_cls   = e_u[`U_CLS];
wire        e_soft  = e_u[`U_SOFT];                     // (U_SOFT: D2 - not after a page marker or a stopped D1)
always @(posedge clk) if(e_go) begin w_hser <= e_u[`U_SER] && e_cls != `C_UBR && ~e_soft; w_ubg <= e_cls == `C_UBR || e_soft; end
// ---- end step 3 ----
// ---- build step 3: events (docs/CORE3_BUILD.md, Step 3) ----
// An exception reaches W with its micro-op (E's x_exc / x_ev, or the walk's page fault). W does not commit it:
// the registers go back to the instruction's checkpoint (undo), the front end restarts (flush) with ev_go, and D2
// runs the delivery routine (real mode: the INT routine; protected mode: EVP) instead of fetched code. ev_pend
// stays set until the routine's last micro-op commits; a fault in between is a second exception (#DF rules).
wire        pf_now  = wk_need && wk_dn && wk_f;
wire        fp_hold, fp_mf, fp_ld, fp_skip, fp_axp;     // (step 5: c3_fpu)
wire [31:0] fp_d;
// (stall3) E's fault on a later piece of an x87 store-class instruction (its START is out: c3_fpu ABORTs it) waits until
// the store queue is empty, as a page fault's walk does: c3_fpu drops every RF entry up to the ABORT's MARK, so the
// pieces of pending entries still in the queue - older x87 stores, this instruction's committed pieces - would be
// dropped with them, the entries never filled (a hang) or filled with later pieces (tb_c3fpu +gp)
wire        w_xwt   = w_exc && cls == `C_FPU && w_imm[14] && ~w_imm[12] && sq_n != 3'd0;    // (a store piece, not the first)
wire        w_flt   = w_v && ((w_exc && ~w_lslow && ~w_xwt) || pf_now || fp_mf);    // (a load that must walk: its value, and any fault E saw in it, is not real)
wire [7:0]  n_vec   = fp_mf ? 8'd16 : pf_now ? 8'd14 : w_ev[7:0];
function contrib(input [7:0] v); contrib = v == 8'd0 || (v >= 8'd10 && v <= 8'd13); endfunction
wire        n_df    = ev_pend && ((contrib(ev_vec) && contrib(n_vec)) || (ev_vec == 8'd14 && (n_vec == 8'd14 || contrib(n_vec))));
// (an event's micro-ops carry NXT = the EIP it pushes and ILEN 0: a walk restart re-runs the routine)
wire        ev_rs   = ev_pend && w_rs;
assign own_w  = w_v && ((w_st && sq_n == 3'd4) || w_xwt || (w_io && ~io_dn) || (wk_need && ~(wk_dn && ~wk_f && ~w_rs)) || w_flt || fp_hold);
wire        cmt   = w_v && ~own_w;
wire        in_p  = cls == `C_IN && ~io_dn;                 // an IN waiting for its data: its result is not known
assign s_w    = { w_v, w_u[`U_WR], w_u[`U_RD], ~in_p && ~fp_axp, w_u[`U_SPW], w_u[`U_SPR], w_res, w_spv };
assign w_slen = w_u[`U_MLEN] == 4'd1 ? 3'd1 : w_u[`U_MLEN] == 4'd2 ? 3'd2 : 3'd4;
assign sq_push = cmt && w_st;
// (rsucpf) a code page walk (C_PFC) after a microcoded micro-op's walk restart, before anything committed again,
// resumes the routine at the same micro-op (rsu_lv): nothing undone either - the micro-ops before it (POPs' ESP, LSS's /
// LDS's offset register) committed and are not run again (board C3h10: QT_Thunk's RETF left ESP 4 short)
wire        rs_mc   = w_u[`U_MC] || (w_cpf && rsu_lv);
assign undo    = (w_rs && ~rs_mc) || w_flt;
assign rsu_now = w_rs && rs_mc;             // (a microcoded micro-op's walk: restart there, nothing undone)

`ifdef PROFILE_WHY
wire        why_mw;
// 0-2 a commit: a micro-op inside an instruction, an instruction's last one, an x87 instruction's last one; 3 / 4 the store
// queue is full (4: an x87 store in it waits for its data); 5 I/O; 6 page walk; 7 a fault; 8 FNSTSW AX waits for the
// status word; 9 FWAIT / the x87 error check; 10 the FPU's queue is full
assign wwy = ~own_w ? (~w_end ? 4'd0 : cls == `C_FPU ? 4'd2 : 4'd1) :
             (wk_need && ~(wk_dn && ~wk_f && ~w_rs)) ? 4'd6 : w_flt ? 4'd7 :
             (w_io && ~io_dn) ? 4'd5 : (w_st && sq_n == 3'd4) ? (sq_pnd0 ? 4'd4 : 4'd3) : w_xwt ? 4'd7 :
             w_imm[15] ? 4'd8 : why_mw ? 4'd9 : 4'd10;
`endif
// I/O
wire        io_done;
wire [31:0] io_rdata;
wire        io_go = w_v && w_io && sq_n == 3'd0 && ~io_dn;
cpu_io io(
    .clk(clk), .rst_n(rst_n), .dcache_busy(dcache_busy), .rd_do(io_go && cls == `C_IN), .wr_do(io_go && cls == `C_OUT),
    .port(w_y), .len(w_u[`U_SZ] == 2'd0 ? 3'd1 : w_u[`U_SZ] == 2'd1 ? 3'd2 : 3'd4), .wdata(w_x), .done(io_done), .rdata(io_rdata),
    .avalon_io_address(avalon_io_address), .avalon_io_byteenable(avalon_io_byteenable), .avalon_io_read(avalon_io_read),
    .avalon_io_write(avalon_io_write), .avalon_io_writedata(avalon_io_writedata), .avalon_io_readdatavalid(avalon_io_readdatavalid),
    .avalon_io_readdata(avalon_io_readdata), .avalon_io_waitrequest(avalon_io_waitrequest)
);

// architectural writes
function [31:0] merge(input [31:0] old, input [31:0] v, input [1:0] s);
    merge = s == 2'd2 ? v : s == 2'd1 ? { old[31:16], v[15:0] } : { old[31:8], v[7:0] };
endfunction
assign wr_en   = cmt && w_u[`U_WR];
assign wr_idx  = w_u[`U_RD];
assign wr_val  = rp_fix ? rp_ev : w_res;          // (rp_fix: C3_REPLAY only)
assign sp_en   = cmt && w_u[`U_SPW];
assign sp_idx  = w_u[`U_SPR];
assign sp_val  = w_spv;
assign fl_en   = cmt;
assign fl_val  = w_fl;
assign w_df    = w_fl[10];
wire        w_end  = w_u[`U_LAST] || (w_taken && (cls == `C_STR || cls == `C_JCC));     // the instruction ends (a string's exit, INTO's skip too)
assign ckpt    = cmt && (w_end || cls == `C_STR || (cls == `C_UBR && w_u[`U_OP] == 5'd13));   // (UBR 13: a task switch's)
wire        is_sr  = cls == `C_MOVSR, is_fj = cls == `C_FARJ;
assign sg_en   = cmt && (is_sr || is_fj);
assign sg_idx  = is_fj ? 3'd1 : w_u[`U_SR];
// (step 3) a far transfer that sets the CPL (FARJ OP 2: events, gates): CS.RPL = the new CPL (conforming: the old one)
wire [1:0]  cpl_n  = w_ld[42] ? cpl : w_ld[46:45];
assign sg_sel  = (is_fj && w_u[`U_OP] == 5'd2) ? { w_y[15:2], cpl_n } : (is_fj && w_u[`U_OP] == 5'd6) ? { w_y[15:2], cpl } : w_y;
wire        v86l   = (w_u[`U_OP] == 5'd4 && (is_sr || is_fj)) || ((w_u[`U_OP] == 5'd5 || w_u[`U_OP] == 5'd7) && is_fj);       // (step 3) a V86-mode segment load (IRET to V86)
// (step 3) RET / IRET to an outer level (FARJ OP 3: CPL = the selector's RPL): ES DS FS GS that the new CPL may not use
// become null (QEMU's validate_seg: data or non-conforming code with DPL < CPL; FS / GS already null stay)
function vnul(input [63:0] d, input [15:0] sl, input fg);
    vnul = ~(fg && sl[15:2] == 14'd0) && (~d[43] || ~d[42]) && d[46:45] < w_y[1:0];
endfunction
assign segnull = (cmt && is_fj && w_u[`U_OP] == 5'd3 && w_y[1:0] > cpl) ?
                 { vnul(descs[320 +: 64], sels[80 +: 16], 1'b1), vnul(descs[256 +: 64], sels[64 +: 16], 1'b1),
                   vnul(descs[192 +: 64], sels[48 +: 16], 1'b0), 2'b00, vnul(descs[0 +: 64], sels[0 +: 16], 1'b0) } : 6'd0;
wire [63:0] old_d  = descs[{ sg_idx, 6'd0 } +: 64];
assign sg_desc = (is_sr && w_u[`U_OP] == 5'd2) ? 64'd0 :                      // (step 3: OP 2 a null selector)
                 v86l ? { 8'd0, 8'h00, 8'hF3, 4'd0, w_y, 4'd0, 16'hFFFF } :
                 w_u[`U_PM] ? w_ld : { 8'd0, old_d[55:40], 4'd0, w_y, 4'd0, old_d[15:0] };
wire        jump   = w_taken || is_fj;
wire [31:0] dbase  = { w_ld[63:56], w_ld[39:16] };                              // (step 3) a loaded descriptor's base
wire [31:0] dlim   = w_ld[55] ? { w_ld[51:48], w_ld[15:0], 12'hFFF } : { 12'd0, w_ld[51:48], w_ld[15:0] };
wire [15:0] dlim16 = dlim[31:16] != 16'd0 ? 16'hFFFF : dlim[15:0];
wire [31:0] lg_base = w_u[`U_SZ] == 2'd2 ? w_ld[47:16] : { 8'd0, w_ld[39:16] };

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        w_v <= 1'b0; io_dn <= 1'b0; eip <= 32'h0000FFF0; cr0 <= 32'h00000010; cr2 <= 32'd0; cr3 <= 32'd0;
        gdtr_base <= 32'd0; gdtr_limit <= 16'hFFFF; idtr_base <= 32'd0; idtr_limit <= 16'h03FF;
        halted <= 1'b0; rt <= 1'b0; flush <= 1'b0; rs_dfw <= 1'b0; rs_eip <= 32'h0000FFF0; tlbflushall <= 1'b0;
        wk_dn <= 1'b0; wk_f <= 1'b0; srs_p <= 1'b0; smc_p <= 1'b0; tlbinv <= 1'b0; cacheinv <= 1'b0; smc_rs <= 1'b0;
        dr0 <= 32'd0; dr1 <= 32'd0; dr2 <= 32'd0; dr3 <= 32'd0; dr6 <= 32'hFFFF0FF0; dr7 <= 32'h00000400;
        ubr_go <= 1'b0; ubr_t <= 1'b0; ubr_a <= 10'd0; cpl <= 2'd0; int_r <= 1'b0; int_sh <= 1'b0; tf0 <= 1'b0; intf <= 1'b0; rsu_lv <= 1'b0; int_ack <= 1'b0;
        ldtr_sel <= 16'd0; tr_sel <= 16'd0; ldt_base <= 32'd0; tr_base <= 32'd0; ldt_limit <= 16'd0; tr_limit <= 16'd0; tr32 <= 1'b1;
        ev_go <= 1'b0; ev_pend <= 1'b0; ev_vec <= 8'd0; ev_err <= 16'd0; ev_herr <= 1'b0; ev_soft <= 1'b0; ev_intn <= 1'b0; ev_ret <= 32'd0;
        bt_v <= 1'b0; bt_tk <= 1'b0; bt_typ <= 2'd0; bt_nxt <= 32'd0; bt_tgt <= 32'd0;
    end
    else begin
        rt <= cmt && w_end && ~db_tk;      // (a single-step trap: one record with its delivery, as QEMU)
        tlbflushall <= cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd0 && (w_u[`U_SR] == 3'd0 || w_u[`U_SR] == 3'd3);
        ubr_go <= cmt && w_ubg; ubr_t <= w_res[0] && cls == `C_UBR; ubr_a <= w_imm[9:0];
        if(cmt && is_fj && w_u[`U_PM] && w_u[`U_OP] == 5'd2) cpl <= cpl_n;
        if(cmt && is_fj && w_u[`U_PM] && w_u[`U_OP] == 5'd3) cpl <= w_y[1:0];
        if(cmt && is_fj && (w_u[`U_OP] == 5'd4 || w_u[`U_OP] == 5'd5)) cpl <= 2'd3;
        if(cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd0 && w_u[`U_SR] == 3'd0 && ~w_x[0]) cpl <= 2'd0;
        if(cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd3 && w_x[0]) cr0[0] <= 1'b1;
        if(cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd9) cpl <= w_y[1:0];      // (a task switch: the new CS's RPL)
        // (picack) the vector is the PIC's in the take cycle (int_vec, not registered): pic_pair acknowledges the
        // vector of the cycle before interrupt_done, and int_ack is the take registered - delivering the vector of the
        // cycle before the take (registered int_v) set one IRQ in service and ran another's handler when the best
        // request changed in that cycle (IRQ 8 delivered, IR0 in service: tools/lockstep/directed/c3x_pic_ack.S)
        int_r <= int_do && ~int_ack; int_ack <= int_tk || int_hlt;
        if(cmt && w_end) int_sh <= sh_set;
        if(cmt && w_end) tf0 <= w_fl[8];
        if(cmt && w_end) intf <= 1'b0; else if(cmt && clrtf) intf <= 1'b1;
        if(db_tk) dr6[14] <= 1'b1;
        flush <= int_tk || db_tk || int_hlt || (e_go && x_rd && ~e_nrd) || (cmt && w_hser) || w_rs || (cmt && w_srs) || w_flt || rp_fix;
        rs_dfw <= e_go && x_rd && ~e_nrd && ~rp_fix;
        ev_go <= w_flt || ev_rs || int_tk || int_hlt || db_tk;
        // (a code page walk (C_PFC) before the restarted micro-op committed again: the same restart point)
        rsu <= rsu_now; if(w_rs && w_u[`U_MC]) rsu_a <= w_u[`U_UA];
        if(w_rs && w_u[`U_MC]) rsu_lv <= 1'b1; else if(cmt || w_flt) rsu_lv <= 1'b0;
        if(int_tk || int_hlt || db_tk) begin
            ev_pend <= 1'b1; ev_vec <= db_tk ? 8'd1 : int_qv; ev_err <= 16'd0; ev_herr <= 1'b0; ev_soft <= 1'b0; ev_intn <= 1'b0;
            ev_ret <= int_hlt ? eip : jump ? w_tgt : w_u[`U_NXT];
        end
        if(int_hlt) halted <= 1'b0;
        if(w_flt) begin
            ev_pend <= 1'b1; ev_vec <= n_df ? 8'd8 : n_vec;
            ev_err  <= (n_df || ~w_u[`U_PM] || fp_mf) ? 16'd0 : pf_now ? { 13'd0, wk_err } : w_ev[23:8];
            ev_herr <= w_u[`U_PM] && (n_df || pf_now || (w_ev[24] && ~fp_mf));
            ev_soft <= ~pf_now && ~n_df && w_ev[25] && cls == `C_EXC && w_ev[7:0] != 8'd1;
            ev_intn <= ~pf_now && ~n_df && w_ev[25] && cls == `C_EXC && w_ev[7:0] != 8'd1 && w_ev[8] && ~w_ev[24];
            if(~ev_pend) ev_ret <= (~pf_now && ~fp_mf && w_ev[25]) ? w_u[`U_NXT] : w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] };
            else if(ev_soft) ev_ret <= ev_rf;       // (a fault delivering INT n: it returns to the INT)
            if(~ev_pend) ev_rf <= w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] };
            if(pf_now) cr2 <= wk_cr2;
        end
        else if(cmt && w_end && ~int_tk && ~db_tk) ev_pend <= 1'b0;
        rs_eip <= (e_go && x_rd && ~e_nrd) ? x_rdt : w_rs ? w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] } :
                  (w_srs && ~w_u[`U_LAST] && ~w_taken) ? w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] } :
                  (is_fj || w_taken) ? w_tgt : w_u[`U_NXT];   // (a taken jump made serializing: step 3)
        if(rp_fix) rs_eip <= w_u[`U_NXT];
        if(e_go) w_v <= 1'b1; else if(cmt || w_rs || w_flt) w_v <= 1'b0;
        // (step 4) BTB training: a near jump of the table (not microcode) committed
        bt_v   <= cmt && (~w_u[`U_MC] || cls == `C_CALL) && (cls == `C_JCC || cls == `C_JMP || cls == `C_CALL || cls == `C_RET || cls == `C_LOOP);
        bt_tk  <= w_taken;
        bt_typ <= (cls == `C_JCC || cls == `C_LOOP) ? 2'd0 : cls == `C_JMP ? 2'd1 : cls == `C_CALL ? 2'd2 : 2'd3;
        bt_nxt <= w_u[`U_NXT]; bt_tgt <= w_tgt;
        // ---- step 3 (memory side) ----
        tlbinv <= cmt && cls == `C_INVLPG && w_u[`U_OP] == 5'd0;
        cacheinv <= cmt && cls == `C_INVLPG && w_u[`U_OP] == 5'd1;
        smc_rs <= cmt && w_smcr;
        if(w_rs || w_flt || (cmt && w_ck)) begin srs_p <= 1'b0; smc_p <= 1'b0; end
        else begin if((cmt && w_srs0) || st_late) srs_p <= 1'b1; if((cmt && w_smc) || st_late) smc_p <= 1'b1; end
        if(wk_done && wk_need) begin wk_dn <= 1'b1; wk_f <= wk_flt; wk_rpa <= wk_pa; wk_rpa2 <= wk_pa2; end
        else if(cmt || w_rs || w_flt) wk_dn <= 1'b0;
        // ---- end step 3 ----
        if(cmt) io_dn <= 1'b0; else if(io_done) io_dn <= 1'b1;
        if(cmt && w_end) eip <= jump ? w_tgt : w_u[`U_NXT];
        if(cmt) case(cls)
            `C_MOVCR: case(w_u[`U_OP])
                5'd0: case(w_u[`U_SR])
                    3'd0: cr0 <= (w_x & 32'hE005002F) | 32'h00000010;
                    3'd2: cr2 <= w_x;
`ifdef CPU586
                    3'd4: ;                                                     // (CPU586) CR4: below
`endif
                    default: cr3 <= w_x;
                    endcase
                5'd1: case(w_u[`U_SR])                                          // (step 3) MOV DRn
                    3'd0: dr0 <= w_x;
                    3'd1: dr1 <= w_x;
                    3'd2: dr2 <= w_x;
                    3'd3: dr3 <= w_x;
                    3'd4, 3'd6: dr6 <= w_x | 32'hFFFF0FF0;
                    default: dr7 <= w_x | 32'h00000400;
                    endcase
                5'd2: cr0[3] <= 1'b0;                                           // CLTS
                5'd3: cr0[3:1] <= w_x[3:1];                                     // LMSW (PE can be set, not cleared)
                5'd4: begin ldtr_sel <= w_y; ldt_base <= dbase; ldt_limit <= dlim16; end   // LLDT
                5'd5: begin ldtr_sel <= w_y; ldt_base <= 32'd0; ldt_limit <= 16'd0; end    // LLDT null
                5'd6: begin tr_sel <= w_y; tr_base <= dbase; tr_limit <= dlim16; tr32 <= w_ld[43]; end   // LTR
                5'd7: begin tr_sel <= w_y; tr_base <= 32'd0; tr_limit <= 16'd0; end    // LTR null
                5'd8: cr0[3] <= 1'b1;                                           // (a task switch: TS)
                default: ;                                                      // (9: CPL, below)
                endcase
            `C_LGDT: if(w_u[`U_OP] == 5'd0) begin gdtr_base <= lg_base; gdtr_limit <= w_ld[15:0]; end
                     else begin idtr_base <= lg_base; idtr_limit <= w_ld[15:0]; end
            `C_HLT: halted <= 1'b1;
            default: ;
        endcase
    end
end
`ifdef C3_REPLAY
always @(posedge clk) if(rst_n && cmt && w_end && ~db_tk) rp_cnt <= rp_cnt + 64'd1;     // (= the retire records: rt)
`endif
always @(posedge clk) begin
    if(cmt && cls == `C_INVLPG) tlbinv_a <= w_lin;                                        // (step 3)
    if(e_go) begin w_slow <= e_slow && ~x_lim; w_cross <= { 1'b0, e_lin[11:0] } + { 9'd0, e_u[`U_MLEN] } > 13'h1000; end   // (step 3)
end
always @(posedge clk) if(e_go) begin
    w_u <= e_u; w_res <= rp_esp_e ? { 16'd0, x_res[15:0] } : x_res; w_sd <= x_sd; w_fl <= x_fl; w_taken <= x_taken; w_tgt <= x_tgt; w_x <= x_x; w_y <= x_y;
    w_ld <= x_ld; w_lin <= e_lin; w_spv <= e_spv; w_sc <= e_sc; w_nost <= x_nost || x_lim;
    // (seglim) before a page fault (no walk: w_slow, w_nost) and before what E found in the loaded value
    w_exc <= x_exc || x_lim; w_ev <= x_lim ? { 2'b01, 16'd0, x_lss ? 8'd12 : 8'd13 } : x_ev;
end
else if(io_done && cls == `C_IN) w_res <= merge(w_x, io_rdata, w_u[`U_SZ]);    // (IN: W's result arrives here)
else if(fp_ld) begin w_res <= { eax[31:16], fp_d[15:0] }; w_nost <= fp_skip; end   // (step 5: FNSTSW AX)

`ifdef CPU586
// (CPU586) the time-stamp counter: +1 every clock (in HLT, stalls and FPU waits too, as a P5). WRMSR 10h (MOVCR OP 10:
// the low half, OP 11: the high half) loads EDX:EAX - the value and the load are registered a cycle after W commits it,
// so `cmt` drives none of the counter's enables. CR4: TSD only (MOV CR4 with any other bit set is E's #GP(0)).
reg  [31:0] msr_lo;
reg  [63:0] tsc_new;
reg         tsc_ld;
always @(posedge clk) begin
    if(cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd10) msr_lo <= w_x;
    tsc_new <= { w_x, msr_lo };
end
always @(posedge clk or negedge rst_n)
    if(!rst_n) begin tsc <= 64'd0; tsc_ld <= 1'b0; cr4_tsd <= 1'b0; end
    else begin
        tsc_ld <= cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd11;
        tsc    <= tsc_ld ? tsc_new : tsc + 64'd1;
        if(cmt && cls == `C_MOVCR && w_u[`U_OP] == 5'd0 && w_u[`U_SR] == 3'd4) cr4_tsd <= w_x[2];
    end
`endif

// ---- build step 5: the x87 interface (the FPU in its own clock domain) ----
c3_fpu fpu(
`ifdef PROFILE_WHY
    .why_mw(why_mw),
`endif
    
`ifdef DEBUG_SNAP
           .dg_fp(dg_fp),
`endif
           .clk(clk), .rst_n(rst_n), .clk_fpu(clk_fpu), .e_go(e_go), .e_u(e_u), .e_lin(e_lin),
           .w_v(w_v), .w_u(w_u), .w_ld(w_ld), .cmt(cmt), .undo(undo), .w_flt(w_flt), .cr0(cr0), .vm(x_fl[17]),
           .cs_sel(sels[31:16]), .cs_base({ descs[64+56 +: 8], descs[64+16 +: 24] }),
           .fp_hold(fp_hold), .fp_mf(fp_mf), .fp_ld(fp_ld), .fp_d(fp_d), .fp_skip(fp_skip), .fp_axp(fp_axp), .w_sdok(w_sdok),
           .fp_fill(sq_fill), .fp_fskip(sq_fskip), .fp_fdat(sq_fdat), .sq_pend(sq_pend),
           .irq13(fpu_irq13));
// ---- end step 5 ----

`ifdef DEBUG_SNAP
// debug snapshot records (c3_dbg): W's events, registered (loads only: nothing here feeds W's own decisions)
// (winfix) restart events for the trail: W's flush and its EIP (rs_eip's select), a non-jump micro-op with PT in E
wire        flush_d = int_tk || db_tk || int_hlt || (e_go && x_rd && ~e_nrd) || (cmt && w_hser) || w_rs || (cmt && w_srs) || w_flt;
wire        dg_npt  = e_go && e_u[`U_PT] && e_cls != `C_JCC && e_cls != `C_JMP && e_cls != `C_CALL && e_cls != `C_RET && e_cls != `C_LOOP;
wire [31:0] rs_nx   = (e_go && x_rd && ~e_nrd) ? x_rdt : w_rs ? w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] } :
                      (w_srs && ~w_u[`U_LAST] && ~w_taken) ? w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] } :
                      (is_fj || w_taken) ? w_tgt : w_u[`U_NXT];
always @(posedge clk)
    dg_wst <= { w_v, own_w, cmt, w_st, w_flt, fp_hold, fp_mf, wk_need, wk_dn, wk_f, wk_req, ev_pend, int_r, w_io, io_dn, srs_p,
                smc_p, w_hser, w_slow, w_cross, cls, 6'd0 };
always @(posedge clk) begin
    dg_exc  <= rst_n && w_flt;
    dg_soft <= ~pf_now && ~fp_mf && ~n_df && w_ev[25] && w_ev[7:0] != 8'd1;
    dg_evp  <= ev_pend;
    dg_vec  <= n_df ? 8'd8 : n_vec;
    dg_err  <= (n_df || fp_mf) ? 16'd0 : pf_now ? { 13'd0, wk_err } : w_ev[23:8];
    dg_cr2  <= pf_now ? wk_cr2 : cr2;
    dg_xfer <= rst_n && cmt && (is_fj || (w_taken && w_end && cls != `C_STR && cls != `C_EXC));
    dg_from <= w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] };
    dg_fbase <= { descs[64+56 +: 8], descs[64+16 +: 24] };
    dg_to   <= w_tgt;
    dg_int  <= rst_n && (int_tk || int_hlt || db_tk);
    dg_ivec <= db_tk ? 8'd1 : int_qv;
    dg_iret <= int_hlt ? eip : jump ? w_tgt : w_u[`U_NXT];
    dg_cm   <= rst_n && cmt;
    dg_cf   <= { wr_en, wr_idx, sp_en, w_st, w_end };
    dg_cv   <= wr_en ? w_res : sp_en ? w_spv : (cls == `C_FPU && ~w_st) ? w_ld[31:0] : w_sd;    // (quake: an x87 load's data)
    dg_ca   <= w_lin;
    dg_sd   <= w_sd;
    dg_rv   <= rst_n && (flush_d || dg_npt);
    dg_rf   <= { int_tk || db_tk || int_hlt, e_go && x_rd && ~e_nrd, cmt && w_hser, w_rs, cmt && w_srs, w_flt,
                 e_go && e_u[`U_PT], e_go && x_taken, e_go && e_slow, dg_npt };
    dg_re   <= flush_d ? rs_nx : e_u[`U_PTG];
    dg_rx   <= e_u[`U_NXT];
end
`endif

// synthesis translate_off
always @(posedge clk) if(rst_n && cmt) begin
    if(cls == `C_UD) begin
        $display("[core3] NOT BUILT YET at EIP %h (bytes %h %h%s) - stopping", w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] },
                 w_u[`U_IMM] >> 8 & 8'hFF, w_u[`U_IMM] & 8'hFF, (w_u[`U_IMM] >> 16 & 1) != 0 ? ", after 0F" : "");
        $finish;
    end
    if(cls == `C_PFC) $display("[core3] C_PFC committed - must not happen");
    if($test$plusargs("c3w"))
        $display("[c3 W] %0t eip %h cls %0d res %h -> r%0d (%b) sp %b %h st %b %h=%h fl %h tk %b %h", $time,
                 w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] }, cls, w_res, w_u[`U_RD], w_u[`U_WR], w_u[`U_SPW], w_spv,
                 w_st, w_lin, w_sd, w_fl, w_taken, w_tgt);
end
// (gate) +c3x: E -> W hand-overs and W's commits, cycle by cycle (with E's redirect)
always @(posedge clk) if(rst_n && $test$plusargs("c3x") && (e_go || w_v || flush))
    $display("[c3 x] %0t e_go %b e_nxt %h pt %b x_rd %b x_rdt %h | w_v %b w_nxt %h cmt %b own %b end %b | int_tk %b db_tk %b hser %b srs %b blk %b int_r %b if %b sh %b | flush %b", $time,
             e_go, e_u[`U_NXT], e_u[`U_PT], x_rd, x_rdt, w_v, w_u[`U_NXT], cmt, own_w, w_end, int_tk, db_tk, w_hser, w_srs, blk_w, int_r, w_fl[9], int_sh, flush);
always @(posedge clk) if(rst_n && $test$plusargs("c3ev") && (w_rs || (cmt && w_srs) || flush))
    $display("[c3 rs] %0t w_rs %b mc %b ua %0d srs %b cls %0d flush %b rsu %b rs_eip %h", $time, w_rs, w_u[`U_MC], w_u[`U_UA], cmt && w_srs, cls, flush, rsu, rs_eip);
always @(posedge clk) if(rst_n && w_flt) begin
    if(ev_pend && ev_vec == 8'd8) begin
        $display("[core3] SHUTDOWN: a fault (vector %0d) while delivering a double fault - stopping", n_vec);
        $finish;
    end
    if(cls == `C_UD)
        $display("[core3] #UD at EIP %h (bytes %h %h%s)", w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] },
                 w_u[`U_IMM] >> 8 & 8'hFF, w_u[`U_IMM] & 8'hFF, (w_u[`U_IMM] >> 16 & 1) != 0 ? ", after 0F" : "");
    if($test$plusargs("c3ev"))
        $display("[c3 ev] %0t exception %0d at %h (err %h, cr2 %h)%s", $time, n_vec, w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] },
                 pf_now ? { 13'd0, wk_err } : w_ev[23:8], wk_cr2, n_df ? " -> #DF" : "");
end
always @(posedge clk) if(rst_n && $test$plusargs("c3pg")) begin
    if(w_rs) $display("[c3 pg] %0t W restarts %s at %h after its walk", $time, w_cpf ? "the code fetch" : "a load", w_u[`U_NXT] - { 28'd0, w_u[`U_ILEN] });
    if(cmt && w_st && w_u[`U_LAST]) $display("[c3 pg] %0t W store %h -> pa %h%s", $time, w_lin, { w_spa, w_lin[11:0] }, w_smc ? " (SMC restart)" : "");
end
// synthesis translate_on
endmodule
