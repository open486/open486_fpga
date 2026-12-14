// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// cpu_core2: our second x86 core - staged (D | A | X | W) with one shared datapath; complex
// instructions will run as microcode (docs/CORE2_DESIGN.md). A drop-in for core 1 / ao486
// (same ports), selected with `define OWN_CORE2 (with OWN_CORE, whose testbench hooks it shares:
// eip, r[], sel[], sd[], rt_valid, rt_eflags keep core 1's names and meanings).
//
// Chunks C1-C2 (this version, real mode): register / immediate / memory forms of MOV, ALU, TEST,
// INC/DEC, NOT/NEG, XCHG, LEA, MOVZX/MOVSX, SETcc, segment register moves, PUSH/POP (registers,
// immediates, segment registers, memory), CALL/RET/JMP near (direct and indirect), Jcc, JMP far,
// CBW/CWD, flag ops, IN/OUT, HLT. One micro-op per stage, in order; A stalls while a source
// register or segment has a write pending in X or W (no forwarding yet); X takes the flags from
// W when W writes them. Loads issue from A (not past an older store still in X / W); stores and
// all architectural writes happen in W; a taken transfer redirects at W (younger micro-ops are
// dropped), and so does a store into code already fetched (refetch after it).
module cpu_core2(
    input               clk,
    input               rst_n,
    input               interrupt_do,
    input   [7:0]       interrupt_vector,
    output              interrupt_done,
    output              shutdown,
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
    output              fpu_irq13,
    output  [15:0]      avalon_io_address,
    output  [3:0]       avalon_io_byteenable,
    output              avalon_io_read,
    input               avalon_io_readdatavalid,
    input   [31:0]      avalon_io_readdata,
    output              avalon_io_write,
    output  [31:0]      avalon_io_writedata,
    input               avalon_io_waitrequest
);
`include "c2_defs.vh"

//==============================================================================
// architectural state (written in W only)
//==============================================================================
localparam [2:0] ES = 3'd0, CS = 3'd1, SS = 3'd2, DS = 3'd3, FS = 3'd4, GS = 3'd5;
reg  [31:0] r   [0:7];                  // EAX ECX EDX EBX ESP EBP ESI EDI
reg  [31:0] t   [0:7];                  // microcode temporaries T0-T7 (register numbers 8-15)
reg  [15:0] sel [0:5];
reg  [63:0] sd  [0:5];                  // descriptor caches (descriptor layout)
reg  [31:0] eip;                        // the architectural EIP: the next instruction to retire
reg         f_cf, f_pf, f_af, f_zf, f_sf, f_tf, f_if, f_df, f_of, f_nt, f_rf, f_vm, f_ac, f_id;   // (f_id: EFLAGS.ID, software-toggled: CPUID present)
reg  [1:0]  f_iopl;
reg         cr0_pe, cr0_pg, cr0_wp, cr0_am, cr0_cd, cr0_nw, cr0_mp, cr0_em, cr0_ts, cr0_ne;
reg  [31:0] cr2, cr3;
reg  [31:0] dr0, dr1, dr2, dr3, dr6, dr7;   // debug registers (stored; no breakpoints, as core 1)
reg         halted, stopped;
// an event's micro-ops (INT / exception / interrupt delivery, task switch) end with a jump that W redirects; until it
// does, D must not run on with the instruction it held or the stale queue - that is the wrong context (a task switch
// back to A decoded task B's code: an RMW of A's page 0 set its page entry's A / D bits, gen_rand --mode task)
reg         d_evw;
reg  [31:0] idtr_base, gdtr_base;
reg  [15:0] idtr_limit, gdtr_limit;
reg  [15:0] ldtr_sel, tr_sel;
reg  [63:0] tr_d;                       // the TSS descriptor (LTR)
reg  [63:0] ldtr_d;                     // the LDT descriptor (P = 0: none)
reg         cs_pm;                      // CS was loaded in protected mode (CPL = CS.RPL)
// events: an exception / INT n / a hardware interrupt to deliver; D generates its micro-ops
reg         ev_pend;
reg  [7:0]  ev_vec;
reg  [31:0] ev_ret;                     // the IP pushed: the faulting instruction's, or the next one's
reg  [31:0] ev_eip0;                    // INT n's own EIP (a fault while delivering it is reported there)
reg  [15:0] ev_err;                     // its error code
reg         ev_haserr, ev_soft;         // pushes an error code; INT n / INT3 / INTO (gate DPL checked)
reg         ev_g32, ev_igate;           // protected mode: the gate is 32-bit; an interrupt gate (IF = 0)
reg         ev_dlv;                     // the event's micro-ops have started (a fault now: #DF rules)
reg         ev_df;                      // delivering a double fault (a fault now: shutdown)
reg         ev_inner;                   // the target CS is more privileged: stack switch from the TSS
reg         ev_vm;                      // the event interrupted V86 code (GS FS DS ES pushed, then null)
reg  [1:0]  ev_ncpl;                    // its CPL
// hardware task switch (C5): run as an event (ev_pend) whose micro-ops are the switch's (ev_ts). JMP / CALL / IRET start it
// from W (C_TSS start, w_tsgo); an event's task gate from its gate check. ev_tsrc: 0 JMP, 1 CALL, 2 IRET, 3 INT / exception
// (bit 0: nested - back link, NT); ev_tsc: the old task is saved and TR loaded - a fault now belongs to the new task
reg         ev_ts, ev_tsc;
reg  [1:0]  ev_tsrc;
reg         far_gate, cg32;             // far CALL / JMP: through a call gate; a 32-bit gate
reg  [4:0]  cgcnt;                      // its parameter count
reg  [31:0] oss_base;                   // the old SS base and size, kept at a stack switch (call-gate parameters)
reg         oss32;
reg         qf_r;
reg  [3:0]  qfault;                     // a code fault at the prefetch FIFO head (14 #PF, 15 limit)
reg         int_shadow;                 // interrupts inhibited until the next instruction retires (STI, MOV / POP SS)
reg         int_ack;
reg         rt;                         // an instruction retired last cycle (the lockstep record)

function [31:0] dbase(input [63:0] d); dbase = { d[63:56], d[39:16] }; endfunction
function [63:0] realseg(input [63:0] d, input [15:0] s); realseg = { 8'd0, d[55:40], 4'd0, s, 4'd0, d[15:0] }; endfunction
function [63:0] v86seg(input [15:0] sl); v86seg = { 8'd0, 8'h00, 8'hF3, 4'd0, sl, 4'd0, 16'hFFFF }; endfunction   // (as core 1)
wire [31:0] eflags = { 10'd0, f_id, 2'd0, f_ac, f_vm, f_rf, 1'b0, f_nt, f_iopl, f_of, f_df, f_if, f_tf, f_sf, f_zf, 1'b0, f_af, 1'b0, f_pf, 1'b1, f_cf };
wire [5:0]  aflags = { f_of, f_sf, f_zf, f_af, f_pf, f_cf };
wire [31:0] cr0 = { cr0_pg, cr0_cd, cr0_nw, 10'd0, cr0_am, 1'b0, cr0_wp, 10'd0, cr0_ne, 1'b1, cr0_ts, cr0_em, cr0_mp, cr0_pe };
wire        code32 = sd[CS][54];
wire [1:0]  cpl = ~cr0_pe ? 2'd0 : f_vm ? 2'd3 : cs_pm ? sel[CS][1:0] : 2'd0;
wire        pm_now = cr0_pe && ~f_vm;   // protected mode (not V86): segment loads read descriptors
function [31:0] dlimit(input [63:0] d); dlimit = d[55] ? { d[51:48], d[15:0], 12'hFFF } : { 12'd0, d[51:48], d[15:0] }; endfunction
// a selector beyond its descriptor table (or a TI = 1 selector without an LDT)
function dout(input [15:0] sl);
    dout = sl[2] ? (ldtr_d[47] == 1'b0 || { 16'd0, sl[15:3], 3'b111 } > dlimit(ldtr_d)) : ({ 16'd0, sl[15:3], 3'b111 } > { 16'd0, gdtr_limit });
endfunction
`ifdef NO_FPU
localparam HAS_FPU = 1'b0;
`else
localparam HAS_FPU = 1'b1;
`endif
wire        stack32 = sd[SS][54];

//==============================================================================
// memory unit, I/O
//==============================================================================
wire        read_done, read_page_fault, read_ac_fault, write_done, write_page_fault, write_ac_fault;
wire [63:0] read_data;
// (#58 step 2b, docs/MEMPIPE.md) the memory pipe's port: one load or store per cycle, taken or not (never
// held); results in order, as pulses
wire        mp_req, mp_wr, mp_slow, mp_rmw, mp_acc, mp_st_fast, mp_ld_done, mp_ld_pf, mp_ld_ac, mp_st_done, mp_st_pf, mp_st_ac, mp_busy;
wire [31:0] mp_addr, mp_wdata, mp_la, mp_sa;
wire [3:0]  mp_len, mp_la_len, mp_sa_len;
wire [1:0]  mp_la_cpl, mp_sa_cpl;
wire [63:0] mp_ld_data;
wire        p_wtake;                    // W's store (or x87 piece store) taken this cycle
wire        p_flush;                    // (= flush: W redirected last cycle - the pipe drops the loads it holds)
// read_* / write_*: the pipe's results as the stages see them: a load's done / fault for the oldest waiting stage, a store's done at accept
// (decided fast) or later (slow)
assign read_done  = mp_ld_done; assign read_page_fault  = mp_ld_pf; assign read_ac_fault  = mp_ld_ac; assign read_data = mp_ld_data;
assign write_done = (p_wtake && mp_st_fast) || mp_st_done; assign write_page_fault = mp_st_pf; assign write_ac_fault = mp_st_ac;
wire        code_wait;
reg         pr_reset;
reg  [31:0] pf_eip;                     // where the prefetcher restarts (read with pr_reset): eip, or a jump target from D
// D's branch redirect (C6): JMP rel / CALL rel restart the fetch from D; one in flight at a time
// D redirects in flight (C6: up to two, oldest first): the targets' linear addresses (a store into that code, fetched
// already, makes W refetch after all: dr_bad)
reg  [1:0]  dr_n;
reg  [31:0] dr_lin0, dr_lin1;
reg         dr_bad0, dr_bad1;
reg         a_sirb, x_sirb, w_sirb;
reg  [31:0] si_ckpt;                    // ESI before MOVS / LODS's load stepped it
reg         a_jr, x_jr, w_jr;           // this micro-op made a D redirect (holds the oldest dr entry when it reaches W)
reg  [31:0] a_ptgt, x_ptgt;             // its predicted target (offset; RET: from the return stack)
// return-address stack (C6): near CALL pushes its return offset when it issues, near RET pops; D2 redirects the
// RET's jump micro-op to the top entry, W flushes only if the real target differs (w_pmatch). Wrong-path calls
// can leave it out of step - that only costs a misprediction.
reg  [31:0] ras [0:7];
reg  [2:0]  ras_sp;                     // the next free entry
reg  [3:0]  ras_n;                      // valid entries (0-8)
reg         w_pmatch;                   // W: the jump's real target is the predicted one
reg         a_pred, x_pred, w_pred;     // this micro-op's jump was redirected by D
wire [67:0] pf_data;
wire        pf_empty;
wire        pf_accept;
wire        dcache_busy;
wire [31:0] pf_code_cr2, pf_read_cr2, pf_write_cr2;
wire [15:0] pf_code_err, pf_read_err, pf_write_err;
reg         a_pf;                       // A's read faulted (page / alignment): the micro-op carries the fault on
reg  [15:0] a_pf_err;
reg  [31:0] a_pf_cr2;
reg         a_pf_ac;
reg         tlbflushall_do;             // a CR3 / CR0 write: flush the TLB (one cycle)
wire        tlbflushsingle_done;
reg  [31:0] rd_addr, wr_addr, wr_data;
reg         rd_sys, wr_sys;             // system access (descriptor / gate / TSS): page checks as supervisor (CPU_DIFFERENCES T9)
wire [1:0]  rd_cpl = rd_sys ? 2'd0 : cpl, wr_cpl = wr_sys ? 2'd0 : cpl;
reg  [3:0]  rd_len;
reg  [2:0]  wr_len;
reg         rd_rmw;

cpu_memory mem(
    .clk(clk), .rst_n(rst_n), .read_cpl(rd_cpl), .write_cpl(wr_cpl),
    .tlbcheck_do(1'b0), .tlbcheck_done(), .tlbcheck_page_fault(), .tlbcheck_address(32'd0), .tlbcheck_rw(1'b0),
    .dcache_busy(dcache_busy),
    .tlbflushsingle_do(invl_rq), .tlbflushsingle_done(tlbflushsingle_done), .tlbflushsingle_address(w_lin), .tlbflushall_do(tlbflushall_do),
    .invdcode_do(1'b0), .invdcode_done(), .invddata_do(1'b0), .invddata_done(), .wbinvddata_do(1'b0), .wbinvddata_done(),
    .prefetch_cpl(cpl), .prefetch_eip(pf_eip_m), .cs_cache(sd[CS]),
    .cr0_pg(cr0_pg), .cr0_wp(cr0_wp), .cr0_am(cr0_am), .cr0_cd(cr0_cd), .cr0_nw(cr0_nw), .acflag(f_ac), .cr3(cr3),
    .prefetchfifo_accept_do(pf_accept), .prefetchfifo_accept_data(pf_data), .prefetchfifo_accept_empty(pf_empty),
    .pipeline_after_read_empty(1'b1), .pipeline_after_prefetch_empty(code_wait),
    .tlb_code_pf_cr2(pf_code_cr2), .tlb_code_pf_error_code(pf_code_err), .tlb_check_pf_cr2(), .tlb_check_pf_error_code(),
    .tlb_write_pf_cr2(pf_write_cr2), .tlb_write_pf_error_code(pf_write_err), .tlb_read_pf_cr2(pf_read_cr2), .tlb_read_pf_error_code(pf_read_err),
    .pr_reset(pr_reset || pr_fr), .exe_reset(1'b0), .wr_reset(mem_wr_reset),
    .avm_address(avm_address), .avm_writedata(avm_writedata), .avm_byteenable(avm_byteenable), .avm_burstcount(avm_burstcount),
    .avm_write(avm_write), .avm_read(avm_read), .avm_waitrequest(avm_waitrequest), .avm_readdatavalid(avm_readdatavalid),
    .avm_readdata(avm_readdata),
    .mp_req(mp_req), .mp_wr(mp_wr), .mp_addr(mp_addr), .mp_len(mp_len), .mp_wdata(mp_wdata), .mp_slow(mp_slow), .mp_rmw(mp_rmw), .mp_flush(p_flush),
    .mp_la(mp_la), .mp_la_len(mp_la_len), .mp_la_cpl(mp_la_cpl), .mp_sa(mp_sa), .mp_sa_len(mp_sa_len), .mp_sa_cpl(mp_sa_cpl),
    .mp_acc(mp_acc), .mp_st_fast(mp_st_fast), .mp_ld_done(mp_ld_done), .mp_ld_data(mp_ld_data), .mp_ld_pf(mp_ld_pf), .mp_ld_ac(mp_ld_ac),
    .mp_st_done(mp_st_done), .mp_st_pf(mp_st_pf), .mp_st_ac(mp_st_ac), .mp_busy(mp_busy)
);

reg         io_rd_c, io_wr_c;
reg  [15:0] io_port;
reg  [2:0]  io_len;
reg  [31:0] io_wdata;
wire        io_done;
wire [31:0] io_rdata;
cpu_io io(
    .clk(clk), .rst_n(rst_n), .dcache_busy(dcache_busy), .rd_do(io_rd_c), .wr_do(io_wr_c), .port(io_port), .len(io_len),
    .wdata(io_wdata), .done(io_done), .rdata(io_rdata),
    .avalon_io_address(avalon_io_address), .avalon_io_byteenable(avalon_io_byteenable), .avalon_io_read(avalon_io_read),
    .avalon_io_write(avalon_io_write), .avalon_io_writedata(avalon_io_writedata), .avalon_io_readdatavalid(avalon_io_readdatavalid),
    .avalon_io_readdata(avalon_io_readdata), .avalon_io_waitrequest(avalon_io_waitrequest)
);

//==============================================================================
// F: the instruction queue (24 bytes) filled from the prefetch FIFO
//==============================================================================
reg  [191:0] q;
reg  [5:0]   qn;
reg  [4:0]   consume;                   // bytes the instruction latched last cycle takes off the queue
wire [3:0]   pf_cnt  = pf_data[67:64];
wire         pf_take = ~pr_reset && ~pr_fr && ~pf_empty && pf_cnt != 4'd0 && pf_cnt <= 4'd8 &&
                       ({ 1'b0, qn } - { 1'b0, consume } + { 3'd0, pf_cnt }) <= 7'd24;
assign pf_accept = pf_take;

// C6 branch target buffer (docs/CORE2_DESIGN.md): taken branches predicted as their bytes enter the queue.
// 64 entries by EIP[8:3] (the 8-byte block; one branch per block). A chunk (up to 8 bytes, aligned or not: after a
// restart the first one starts at the target) touches at most two blocks; both are looked up, the earlier branch wins: { tag EIP[20:9],
// the branch's last byte in the block, target EIP }. When a chunk holding that byte is appended, only the bytes up
// to it go in and the prefetcher restarts at the target (pr_fr: a restart that keeps the queue). The prediction
// rides along (fp FIFO, then n_/d_fp*); D2 checks it against its own decision: agree -> the jump issues with no
// refetch; disagree -> D2 redirects as before; an instruction that runs past the cut (the BTB entry was for other
// code) is refetched from its start. Trained by D2's taken redirects (JMP / CALL rel, predicted-taken Jcc / LOOP),
// an entry dropped when D2 finds it wrong. `C6_NO_BTB` builds without it.
`ifdef C6_NO_BTB
localparam BTB_ON = 1'b0;
`else
localparam BTB_ON = 1'b1;
`endif
reg         pr_fr;                      // fetch redirect (prefetcher restart at fr_tgt, queue kept)
reg  [31:0] fr_tgt;
reg  [31:0] f_eip;                      // EIP of the next byte appended to the queue
wire [31:0] pf_eip_m = (pr_fr && ~pr_reset) ? fr_tgt : pf_eip;
reg  [48:0] btba [0:63], btbb [0:63];   // two ways, LUT RAM: { indirect (1), CALL (1), tag (12), last byte (3), target (32) }
reg  [18:0] btbr [0:63];                // (C8) the RET way, LUT RAM: { tag (12), a RET's byte (3), a later RET's byte (3), that one valid }
                                        //  - two RETs per block (tiny functions); the target is the return stack's
reg  [63:0] btb_va, btb_vb, btb_lru;    // valid bits; the way the next new entry of a set replaces
reg  [63:0] btb_vr;
reg  [1:0]  fp_n;                       // predictions appended, not yet handed to D2 (oldest first)
reg         fp_pop;                     // D1 used the head entry last cycle: drop it now
reg         st_r_v;                     // W committed a store last cycle (st_r_lin): checked against the redirect
reg  [31:0] st_r_lin;                   //  targets one cycle late (a target pushed in that cycle - timing)
// (timing) the lookup is done a cycle ahead, for the address the next chunk will start at (f_eip_n), into registers;
// only the range check against the chunk's length is left for the cycle the chunk arrives. A BTB write in between
// is missed (a stale prediction is caught by D2 like any wrong one)
wire [31:0] f_eip_n = (pr_reset || pr_fr) ? pf_eip_m : pf_take ? f_eip + { 28'd0, pf_cnt } : f_eip;
wire [17:0] f_b2n   = f_eip_n[20:3] + 18'd1;
reg  [48:0] ba1, bb1, ba2, bb2;
reg         ta1, tb1, ta2, tb2, tr1, tr2;                 // valid, the tag matches, at / after the chunk's start (the RET way: and rx_okc)
reg  [4:0]  ka1, kb1, kr1, ka2, kb2, kr2;                 // (timing, precomputed) bytes of the chunk up to and with the branch's last
reg         l1ba, l1ra, l1rb, l2ba, l2ra, l2rb;           // (timing, precomputed) within a block: b before a, r before a, r before b
// (C8) a RET entry predicts the return address the return stack will hold when that RET reaches D2: rx_c, computed
// from D2's stack and the CALL / RETs in flight (below), registered with the lookup into rx_t. A RET entry counts
// as a hit only when that is known (rx_okc, folded into tr* here: no new term in the hit path). RETs have their own
// way: short code puts a CALL, a JMP and a RET into one 8-byte block (cpu_bench's call/ret loop) - with RETs in
// ways A / B the three thrashed
reg  [31:0] rx_t;
reg  [31:0] rx_c;
reg         rx_okc;
always @(posedge clk) begin : btbl
    reg [48:0] a1, b1, a2, b2; reg [18:0] r1, r2; reg r1x; reg [2:0] o1;
    a1 = btba[f_eip_n[8:3]]; b1 = btbb[f_eip_n[8:3]]; a2 = btba[f_b2n[5:0]]; b2 = btbb[f_b2n[5:0]];
    r1 = btbr[f_eip_n[8:3]]; r2 = btbr[f_b2n[5:0]];
    // the RET way's two RETs of a block (sorted): in the chunk's first block the first one at or after the chunk's
    // start (f_eip_n is the next f_eip: its low bits known a cycle ahead); in its second block the first one
    r1x = r1[6:4] >= f_eip_n[2:0];
    o1  = r1x ? r1[6:4] : r1[3:1];
    ba1 <= a1; bb1 <= b1; ba2 <= a2; bb2 <= b2;
    ka1 <= { 2'b00, a1[34:32] } - { 2'b00, f_eip_n[2:0] } + 5'd1; kb1 <= { 2'b00, b1[34:32] } - { 2'b00, f_eip_n[2:0] } + 5'd1;
    kr1 <= { 2'b00, o1 } - { 2'b00, f_eip_n[2:0] } + 5'd1;
    ka2 <= { 2'b01, a2[34:32] } - { 2'b00, f_eip_n[2:0] } + 5'd1; kb2 <= { 2'b01, b2[34:32] } - { 2'b00, f_eip_n[2:0] } + 5'd1;
    kr2 <= { 2'b01, r2[6:4] } - { 2'b00, f_eip_n[2:0] } + 5'd1;
    ta1 <= btb_va[f_eip_n[8:3]] && a1[46:35] == f_eip_n[20:9] && a1[34:32] >= f_eip_n[2:0];
    tb1 <= btb_vb[f_eip_n[8:3]] && b1[46:35] == f_eip_n[20:9] && b1[34:32] >= f_eip_n[2:0];
    tr1 <= btb_vr[f_eip_n[8:3]] && r1[18:7]  == f_eip_n[20:9] && (r1x || (r1[0] && r1[3:1] >= f_eip_n[2:0])) && rx_okc;
    ta2 <= btb_va[f_b2n[5:0]]  && a2[46:35]  == f_b2n[17:6];
    tb2 <= btb_vb[f_b2n[5:0]]  && b2[46:35]  == f_b2n[17:6];
    tr2 <= btb_vr[f_b2n[5:0]]  && r2[18:7]   == f_b2n[17:6] && rx_okc;
    l1ba <= b1[34:32] < a1[34:32]; l1ra <= o1 < a1[34:32]; l1rb <= o1 < b1[34:32];
    l2ba <= b2[34:32] < a2[34:32]; l2ra <= r2[6:4] < a2[34:32]; l2rb <= r2[6:4] < b2[34:32];
    rx_t <= rx_c;
end
// whether each candidate's last byte lies in the chunk (C8: the positions relative to the chunk's start precomputed)
wire [4:0]  f_cn = { 1'b0, pf_cnt };
wire ha1 = ta1 && ka1 <= f_cn;
wire hb1 = tb1 && kb1 <= f_cn;
wire hr1 = tr1 && kr1 <= f_cn;
wire ha2 = ta2 && ka2 <= f_cn;
wire hb2 = tb2 && kb2 <= f_cn;
wire hr2 = tr2 && kr2 <= f_cn;
// the earliest branch wins: within a block the lower offset (way A, then B on a tie), block 1 before block 2
wire        w1a = ha1 && ~(hb1 && l1ba) && ~(hr1 && l1ra);
wire        w1b = hb1 && ~(ha1 && ~l1ba) && ~(hr1 && l1rb);
wire        w1r = hr1 && ~(ha1 && ~l1ra) && ~(hb1 && ~l1rb);
wire        h1  = ha1 || hb1 || hr1;
wire        w2a = ha2 && ~(hb2 && l2ba) && ~(hr2 && l2ra);
wire        w2b = hb2 && ~(ha2 && ~l2ba) && ~(hr2 && l2rb);
wire        w2r = hr2 && ~(ha2 && ~l2ra) && ~(hb2 && ~l2rb);
wire        btb_hit = BTB_ON && pf_take && (h1 || ha2 || hb2 || hr2) && fp_n != 2'd2;
wire        sa1 = w1a, sb1 = w1b, sa2 = ~h1 && w2a, sb2 = ~h1 && w2b;
wire        btb_r   = w1r || (~h1 && w2r);                // a RET-way hit
wire [48:0] btb_q   = ({49{sa1}} & ba1) | ({49{sb1}} & bb1) | ({49{sa2}} & ba2) | ({49{sb2}} & bb2);
wire [31:0] btb_tg  = btb_r ? rx_t : btb_q[31:0];         // the predicted target (a RET: the return address)
wire [2:0]  btb_kd  = { btb_q[48] && ~btb_r, btb_r, btb_q[47] && ~btb_r };      // its kind (indirect, RET, CALL)
wire        btb_w   = sb1 || sb2;                         // its way (A / B)
wire [4:0]  btb_k5  = ({5{sa1}} & ka1) | ({5{sb1}} & kb1) | ({5{sa2}} & ka2) | ({5{sb2}} & kb2) | ({5{w1r}} & kr1) | ({5{~h1 && w2r}} & kr2);
wire [3:0]  btb_k   = btb_k5[3:0];                        // bytes of the chunk up to and with the branch's last (1-8)
wire [3:0]  pf_app = btb_hit ? btb_k : pf_cnt;
wire [63:0] pf_dm  = btb_hit ? pf_data[63:0] & ~(64'hFFFFFFFFFFFFFFFF << { btb_k, 3'b000 }) : pf_data[63:0];
reg  [31:0] fpe0, fpe1;                 // the prediction's cut: EIP of the byte after the branch (a CALL's return address)
reg  [2:0]  fpk0, fpk1;                 // the entry's kind (bit 2 indirect JMP / CALL r/m, bit 1 RET - from the RET way, bit 0 CALL)
reg  [31:0] fpt0, fpt1;                 // its target
reg  [31:0] fpl0, fpl1;                 // the target's linear address (W stores into it: fpb)
reg         fpb0, fpb1;
reg         fpw0, fpw1;                 // the BTB way it came from
reg         bt_tr, bt_iv, bt_trr, bt_ivr, bt_fp, bt_w;   // (C8) the registered training / invalidation request
reg  [5:0]  bt_i;
reg  [48:0] bt_e;

//==============================================================================
// D: decode -> micro-ops
//==============================================================================
// D1: cpu_decode on the queue head (q_*); its fields are registered into D2's d_* when D2 can take them.
// (T59) Two decoders: an instruction D1 takes with a fast length (fl_ok: no prefixes, fl_len) goes the cycle it reaches
// the head - its fields from a prefix-free copy of the decoder (qf_*: every byte position nearly fixed, no prefix scan);
// anything else waits a cycle anyway (q_rdy_r: the head unchanged since the full decoder found it complete) and takes
// the full decoder's fields registered then (qr_*). Was the full decoder (16-byte prefix scan -> positions -> byte
// selects, ~21 levels) in front of D1's / D2's registers, q_tk and the fetch-prediction compare (-0.9 ns at 58.8 MHz).
wire        q_ready, q_too_long, q_opsize, q_adsize, q_lock, q_rep, q_repne, q_segv, q_2b, q_hasmodrm, q_hassib, q_op32, q_ad32;
wire [2:0]  q_seg, q_rf, q_rm, q_immlen;
wire [3:0]  q_npfx;
wire [4:0]  q_need;
wire [7:0]  q_op, q_modrm, q_sib;
wire [1:0]  q_mod;
wire [31:0] q_disp, q_imm;
wire [15:0] q_imm2;
`define C2_QD(p) \
    wire p``_too_long, p``_opsize, p``_adsize, p``_lock, p``_rep, p``_repne, p``_segv, p``_2b, p``_hasmodrm, p``_hassib, p``_op32, p``_ad32; \
    wire [2:0] p``_seg, p``_rf, p``_rm, p``_immlen; wire [3:0] p``_npfx; wire [4:0] p``_need; wire [7:0] p``_op, p``_modrm, p``_sib; \
    wire [1:0] p``_mod; wire [31:0] p``_disp, p``_imm; wire [15:0] p``_imm2;
`C2_QD(qd)
`C2_QD(qf)
wire        qd_ready;
cpu_decode dec(.win(q[127:0]), .avail(qn > 7'd16 ? 5'd16 : qn[4:0]), .code32(code32), .ready(qd_ready), .need(qd_need),
    .too_long(qd_too_long), .p_opsize(qd_opsize), .p_adsize(qd_adsize), .p_lock(qd_lock), .p_rep(qd_rep), .p_repne(qd_repne),
    .p_seg_valid(qd_segv), .p_seg(qd_seg), .n_prefix(qd_npfx), .two_byte(qd_2b), .opcode(qd_op), .has_modrm(qd_hasmodrm),
    .modrm(qd_modrm), .mod(qd_mod), .rf(qd_rf), .rm(qd_rm), .has_sib(qd_hassib), .sib(qd_sib), .disp(qd_disp), .imm(qd_imm),
    .imm2(qd_imm2), .imm_len(qd_immlen), .op32(qd_op32), .ad32(qd_ad32));
cpu_decode #(.NOPFX(1)) decf(.win(q[127:0]), .avail(5'd16), .code32(code32), .ready(), .need(qf_need),
    .too_long(qf_too_long), .p_opsize(qf_opsize), .p_adsize(qf_adsize), .p_lock(qf_lock), .p_rep(qf_rep), .p_repne(qf_repne),
    .p_seg_valid(qf_segv), .p_seg(qf_seg), .n_prefix(qf_npfx), .two_byte(qf_2b), .opcode(qf_op), .has_modrm(qf_hasmodrm),
    .modrm(qf_modrm), .mod(qf_mod), .rf(qf_rf), .rm(qf_rm), .has_sib(qf_hassib), .sib(qf_sib), .disp(qf_disp), .imm(qf_imm),
    .imm2(qf_imm2), .imm_len(qf_immlen), .op32(qf_op32), .ad32(qf_ad32));
// the full decoder's fields, registered every clock (used when q_rdy_r: then they are the head's)
reg         qr_too_long, qr_opsize, qr_adsize, qr_lock, qr_rep, qr_repne, qr_segv, qr_2b, qr_hasmodrm, qr_hassib, qr_op32, qr_ad32;
reg  [2:0]  qr_seg, qr_rf, qr_rm, qr_immlen;
reg  [3:0]  qr_npfx;
reg  [4:0]  qr_need;
reg  [7:0]  qr_op, qr_modrm, qr_sib;
reg  [1:0]  qr_mod;
reg  [31:0] qr_disp, qr_imm;
reg  [15:0] qr_imm2;
always @(posedge clk) begin
    qr_too_long <= qd_too_long; qr_opsize <= qd_opsize; qr_adsize <= qd_adsize; qr_lock <= qd_lock; qr_rep <= qd_rep;
    qr_repne <= qd_repne; qr_segv <= qd_segv; qr_2b <= qd_2b; qr_hasmodrm <= qd_hasmodrm; qr_hassib <= qd_hassib;
    qr_op32 <= qd_op32; qr_ad32 <= qd_ad32; qr_seg <= qd_seg; qr_rf <= qd_rf; qr_rm <= qd_rm; qr_immlen <= qd_immlen;
    qr_npfx <= qd_npfx; qr_need <= qd_need; qr_op <= qd_op; qr_modrm <= qd_modrm; qr_sib <= qd_sib; qr_mod <= qd_mod;
    qr_disp <= qd_disp; qr_imm <= qd_imm; qr_imm2 <= qd_imm2;
end
assign q_ready = qd_ready;                      // (only registered: q_rdy_r, qf_r)
wire   q_f = fl_ok;
assign q_need     = q_f ? { 1'b0, fl_len } : qr_need;
assign q_too_long = q_f ? 1'b0        : qr_too_long;
assign q_opsize   = q_f ? 1'b0        : qr_opsize;
assign q_adsize   = q_f ? 1'b0        : qr_adsize;
assign q_lock     = q_f ? 1'b0        : qr_lock;
assign q_rep      = q_f ? 1'b0        : qr_rep;
assign q_repne    = q_f ? 1'b0        : qr_repne;
assign q_segv     = q_f ? 1'b0        : qr_segv;
assign q_seg      = q_f ? qf_seg      : qr_seg;
assign q_npfx     = q_f ? 4'd0        : qr_npfx;
assign q_2b       = q_f ? qf_2b       : qr_2b;
assign q_op       = q_f ? qf_op       : qr_op;
assign q_hasmodrm = q_f ? qf_hasmodrm : qr_hasmodrm;
assign q_modrm    = q_f ? qf_modrm    : qr_modrm;
assign q_mod      = q_f ? qf_mod      : qr_mod;
assign q_rf       = q_f ? qf_rf       : qr_rf;
assign q_rm       = q_f ? qf_rm       : qr_rm;
assign q_hassib   = q_f ? qf_hassib   : qr_hassib;
assign q_sib      = q_f ? qf_sib      : qr_sib;
assign q_disp     = q_f ? qf_disp     : qr_disp;
assign q_imm      = q_f ? qf_imm      : qr_imm;
assign q_imm2     = q_f ? qf_imm2     : qr_imm2;
assign q_immlen   = q_f ? qf_immlen   : qr_immlen;
assign q_op32     = q_f ? qf_op32     : qr_op32;
assign q_ad32     = q_f ? qf_ad32     : qr_ad32;
// D2: the instruction being turned into micro-ops (registered decoder fields; d_ready = valid)
reg         d_ready, d_too_long, d_opsize, d_adsize, d_lock, d_rep, d_repne, d_segv, d_2b, d_hasmodrm, d_hassib, d_op32, d_ad32;
reg  [2:0]  d_seg, d_rf, d_rm, d_immlen;
reg  [3:0]  d_npfx;
reg  [4:0]  d_need;
reg  [7:0]  d_op, d_modrm, d_sib;
reg  [1:0]  d_mod;
reg  [31:0] d_disp, d_imm;
reg  [15:0] d_imm2;
// the fetch-time prediction carried with the instruction (C6 BTB): fp = it ends at a predicted cut (fetch went
// on at fpt); fx = it runs past the cut (refetch it); fpb = a store hit the target's code since; fpl its linear
// address; fpe the cut (for dropping the BTB entry)
reg         d_fp, d_fx, d_fpb, n_fp, n_fx, n_fpb;
reg  [31:0] d_fpt, d_fpl, n_fpt, n_fpl;
reg  [8:0]  d_fpe;
reg  [31:0] n_fpe;
reg  [2:0]  d_fpk, n_fpk;
reg         d_fpw, n_fpw;
// EIP of the instruction at the head of the queue (D1): q_eip below.
// (T55 round 3) kept as the previous head's EIP (q_bs) and that instruction's length (q_pl), added here from registers:
// the length decoder's q_need goes straight into q_pl, not through a 5-bit add + 32-bit select into the EIP register
// (21 levels, -0.54 ns at 55 MHz). The add: the low 5 bits (q_pl <= 16, at most one carry out of them), the high 27
// bits q_bs's or q_bs's + 1.
reg  [31:0] q_bs;
reg  [4:0]  q_pl;
wire [5:0]  q_lo    = { 1'b0, q_bs[4:0] } + { 1'b0, q_pl };
wire [26:0] q_bs_h1 = q_bs[31:5] + 27'd1;
wire [31:0] q_eip_s = { q_lo[5] ? q_bs_h1 : q_bs[31:5], q_lo[4:0] };
// (T55) past a predicted branch the head's EIP is its target: q_tk / q_tt, registered as D1 takes the branch, select
// it here - not in front of the EIP register, where the length decode -> q_fpm compare -> 32-bit mux failed 55 MHz
reg         q_tk;
reg  [31:0] q_tt;
wire [31:0] q_eip = q_tk ? q_tt : q_eip_s;
// the decoded-instruction buffer behind D2 (one entry): D1 pushes when it is free, so D1 never waits on D2's table
reg         n_v;
reg  [31:0] n_eip;
reg   n_too_long;
reg   n_opsize;
reg   n_adsize;
reg   n_lock;
reg   n_rep;
reg   n_repne;
reg   n_segv;
reg   n_2b;
reg   n_hasmodrm;
reg   n_hassib;
reg   n_op32;
reg   n_ad32;
reg  [2:0] n_seg;
reg  [2:0] n_rf;
reg  [2:0] n_rm;
reg  [2:0] n_immlen;
reg  [3:0] n_npfx;
reg  [4:0] n_need;
reg  [7:0] n_op;
reg  [7:0] n_modrm;
reg  [7:0] n_sib;
reg  [1:0] n_mod;
reg  [31:0] n_disp;
reg  [31:0] n_imm;
reg  [15:0] n_imm2;
// fast length pre-decoder (core 1's): the length of the common prefix-free one-byte opcodes in a few levels, so the
// queue drops an instruction's bytes in the cycle D1 takes it; anything else uses the registered consume
wire [7:0]  fl_op = q[7:0];
wire [7:0]  fl_mr = q[15:8];
wire [7:0]  fl_sb = q[23:16];
wire [1:0]  fl_mod = fl_mr[7:6];
wire [2:0]  fl_rm  = fl_mr[2:0];
wire [2:0]  fl_ea = fl_mod == 2'b11 ? 3'd0 :
                    code32 ? ((fl_rm == 3'd4 ? 3'd1 : 3'd0) +
                              (fl_mod == 2'b01 ? 3'd1 : fl_mod == 2'b10 ? 3'd4 :
                               (fl_rm == 3'd5 || (fl_rm == 3'd4 && fl_sb[2:0] == 3'd5)) ? 3'd4 : 3'd0))
                           : (fl_mod == 2'b01 ? 3'd1 : fl_mod == 2'b10 ? 3'd2 : fl_rm == 3'd6 ? 3'd2 : 3'd0);
wire [2:0]  fl_iv = code32 ? 3'd4 : 3'd2;
// two-byte (0F xx) opcodes: ModR/M and SIB one byte further on
wire [7:0]  fl_op2 = q[15:8];
wire [7:0]  fl_mr2 = q[23:16];
wire [7:0]  fl_sb2 = q[31:24];
wire [1:0]  fl_mod2 = fl_mr2[7:6];
wire [2:0]  fl_rm2  = fl_mr2[2:0];
wire [2:0]  fl_ea2 = fl_mod2 == 2'b11 ? 3'd0 :
                     code32 ? ((fl_rm2 == 3'd4 ? 3'd1 : 3'd0) +
                               (fl_mod2 == 2'b01 ? 3'd1 : fl_mod2 == 2'b10 ? 3'd4 :
                                (fl_rm2 == 3'd5 || (fl_rm2 == 3'd4 && fl_sb2[2:0] == 3'd5)) ? 3'd4 : 3'd0))
                            : (fl_mod2 == 2'b01 ? 3'd1 : fl_mod2 == 2'b10 ? 3'd2 : fl_rm2 == 3'd6 ? 3'd2 : 3'd0);
wire        fl_g3imm = fl_mr[5:4] == 2'b00;      // F6 / F7 /0 /1: TEST r/m, imm
reg         fl_ok;
reg  [3:0]  fl_len;
always @(*) begin
    fl_ok = 1'b1; fl_len = 4'd1;
    casez(fl_op)
    8'h0F: casez(fl_op2)
        8'b1000????: fl_len = 4'd2 + { 1'b0, fl_iv };                          // Jcc rel16/32
        8'b1001????, 8'hB6, 8'hB7, 8'hBE, 8'hBF, 8'hAF, 8'hA3, 8'hAB, 8'hB3, 8'hBB, 8'hBC, 8'hBD:
                     fl_len = 4'd3 + { 1'b0, fl_ea2 };                         // SETcc, MOVZX/SX, IMUL, BT.., BSF/BSR
        8'hBA:       fl_len = 4'd4 + { 1'b0, fl_ea2 };                         // BT.. r/m, imm8
        8'hA0, 8'hA1, 8'hA8, 8'hA9: fl_len = 4'd2;                             // PUSH / POP FS / GS
        default: fl_ok = 1'b0;
        endcase
    8'b101000??: fl_len = 4'd1 + { 1'b0, fl_iv };                              // MOV AL/eAX <-> moffs
    8'b110100??, 8'b1000011?, 8'h8C, 8'h8E, 8'h8F, 8'hFE, 8'hFF: fl_len = 4'd2 + { 1'b0, fl_ea };
    8'hF6: fl_len = 4'd2 + { 1'b0, fl_ea } + (fl_g3imm ? 4'd1 : 4'd0);
    8'hF7: fl_len = 4'd2 + { 1'b0, fl_ea } + (fl_g3imm ? { 1'b0, fl_iv } : 4'd0);
    8'hE2, 8'hE3, 8'hCD: fl_len = 4'd2;                                        // LOOP, JCXZ, INT n
    8'hC2: fl_len = 4'd3;                                                      // RET imm16
    8'b1010?1??, 8'b1010101?, 8'hC9, 8'hCC, 8'h9C, 8'h9D, 8'h9E, 8'h9F, 8'hF4: fl_len = 4'd1;  // strings, LEAVE, INT3, PUSHF..
    8'b00???0??, 8'b1000010?, 8'b100010??, 8'h8D, 8'b11011???: fl_len = 4'd2 + { 1'b0, fl_ea };   // (D8-DF: x87, #56)
    8'b00???100, 8'hA8, 8'h6A, 8'b0111????, 8'hEB, 8'b10110???: fl_len = 4'd2;
    8'b00???101, 8'hA9, 8'h68, 8'b10111???, 8'hE8, 8'hE9: fl_len = 4'd1 + { 1'b0, fl_iv };
    8'b010?????, 8'b10010???, 8'h98, 8'h99, 8'hF5, 8'hF8, 8'hF9, 8'hFC, 8'hFD, 8'hC3: fl_len = 4'd1;
    8'h80, 8'h82, 8'h83, 8'hC0, 8'hC1, 8'h6B, 8'hC6: fl_len = 4'd3 + { 1'b0, fl_ea };
    8'h81, 8'h69, 8'hC7: fl_len = 4'd2 + { 1'b0, fl_ea } + { 1'b0, fl_iv };
    default: fl_ok = 1'b0;
    endcase
    if(fl_op[7:6] == 2'b00 && fl_op[2:1] == 2'b11 && fl_op != 8'h0F) fl_ok = 1'b0;   // (segment prefixes, PUSH/POP sreg, BCD)
    if({ 2'b00, fl_len } > qn) fl_ok = 1'b0;
end
reg  [31:0] d_eip;                      // EIP of D2's instruction
reg  [6:0]  d_k;                        // micro-op index inside a multi-micro-op instruction
reg         d_sub;
reg         d_lfirst;                   // REP fast path: the next micro-op starts an element (a fault checkpoint)                      // protected-mode segment write: the descriptor load was issued
reg         d_v86r;                     // this IRET returns to V86 (decided at step 3; its own EFLAGS write sets VM)

// the micro-op D produces this cycle
reg         u_last, u_wr, u_fw, u_immb, u_rb_v, u_ra_v, u_ea_b, u_ea_i, u_ad32, u_wr2, u_xlat, u_bto;
reg         u_sirb;                     // MOVS's store: a fault puts ESI back (its load stepped it: si_ckpt)
reg  [3:0]  u_rd2;                      // the second register write (W's port 2), size u_sz2
reg         u_ev;                       // a micro-op of an event's delivery (no self-modifying-code check)
reg         u_split;                    // a protected-mode segment write expanded: this is its descriptor load
reg         u_ret, u_cplov;             // CS return rules (RPL kept); CPL for the checks = imm[1:0] (outer returns)
reg         u_usr;                      // an AM_LIN access made at CPL (the call gate's parameter copy from the old stack);
                                        // every other AM_LIN / AM_DESC access (IDT, IVT, TSS, GDT / LDT) is a supervisor one
reg  [1:0]  u_sz2, u_cnt;               // shift count: 0 none, 1 imm8, 2 one, 3 CL
reg  [5:0]  u_cls;
reg  [4:0]  u_fn;
reg  [1:0]  u_sz, u_msz, u_ea_sc, u_am;
reg  [2:0]  u_mem, u_seg, u_ea_base, u_ea_idx;
reg  [3:0]  u_ra, u_rb, u_rd;
reg  [31:0] u_imm, u_disp, u_tgt;
// (area, 5 Dec 2026) the immediate and the displacement by source number: each micro-op names its source (u_is /
// u_ds), one flat mux after the generator picks the value - decided on 5 bits instead of 32 at every branch (the
// two fields took ~1,300 LUTs each as priority chains). u_iv / u_dv: a value only a task has (an argument / local).
// The displacement is a base plus an offset through one adder (the descriptor-table, TSS and IDT addresses).
reg  [4:0]  u_is, u_ds;
reg  [2:0]  u_ts;                       // (the jump target, the same way)
localparam [2:0] UT_NXT    = 3'd0;   // nxt
localparam [2:0] UT_J      = 3'd1;   // jtgt
localparam [2:0] UT_IMMOP  = 3'd2;   // d_op32 ? d_imm : { 16'd0, d_imm[15:0] }
localparam [2:0] UT_T5     = 3'd3;   // t[5]
localparam [2:0] UT_EIP0   = 3'd4;   // ev_eip0
localparam [2:0] UT_EIP    = 3'd5;   // d_eip
reg  [31:0] u_iv, u_dv;
localparam [4:0] UI_IMM    = 5'd0;   // d_imm
localparam [4:0] UI_0      = 5'd1;   // 32'd0
localparam [4:0] UI_1      = 5'd2;   // 32'd1
localparam [4:0] UI_3      = 5'd3;   // 32'd3
localparam [4:0] UI_4      = 5'd4;   // 32'd4
localparam [4:0] UI_IMM8   = 5'd5;   // { 24'd0, d_imm[7:0] }
localparam [4:0] UI_SIMM8  = 5'd6;   // simm8
localparam [4:0] UI_IMM2   = 5'd7;   // { 16'd0, d_imm2 }
localparam [4:0] UI_IMMOP  = 5'd8;   // d_op32 ? d_imm : { 16'd0, d_imm[15:0] }
localparam [4:0] UI_NIMM16 = 5'd9;   // 32'd0 - { 16'd0, d_imm[15:0] }
localparam [4:0] UI_C2     = 5'd10;   // d_op == 8'hC2 ? { 16'd0, d_imm[15:0] } : 32'd0
localparam [4:0] UI_CA     = 5'd11;   // d_op == 8'hCA ? { 16'd0, d_imm[15:0] } : 32'd0
localparam [4:0] UI_54     = 5'd12;   // d_op[3] ? 32'd5 : 32'd4
localparam [4:0] UI_OP53   = 5'd13;   // { 29'd0, d_op[5:3] }
localparam [4:0] UI_MODRM  = 5'd14;   // { 21'd0, d_op[2:0], d_mod, d_rf, d_rm }
localparam [4:0] UI_NOB    = 5'd15;   // 32'd0 - obytes
localparam [4:0] UI_NXT    = 5'd16;   // nxt
localparam [4:0] UI_RET    = 5'd17;   // ev_ret
localparam [4:0] UI_ERR    = 5'd18;   // { 16'd0, ev_err }
localparam [4:0] UI_VEC    = 5'd19;   // { 24'd0, ev_vec }
localparam [4:0] UI_NCPL   = 5'd20;   // { 30'd0, ev_ncpl }
localparam [4:0] UI_T1RPL  = 5'd21;   // { 30'd0, t[1][1:0] }
localparam [4:0] UI_T4RPL  = 5'd22;   // { 30'd0, t[4][1:0] }
localparam [4:0] UI_T2HI   = 5'd23;   // { 16'd0, t[2][31:16] }
localparam [4:0] UI_T3AR   = 5'd24;   // { 24'd0, t[3][15:8] | 8'h02 }
localparam [4:0] UI_TRAR   = 5'd25;   // { 24'd0, tr_d[47:40] & 8'hFD }
localparam [4:0] UI_TRSEL  = 5'd26;   // { 16'd0, tr_sel }
localparam [4:0] UI_EFL    = 5'd27;   // eflags & ~(ev_tsrc == 2'd2 ? 32'h4000 : 32'd0)
localparam [4:0] UI_NT     = 5'd28;   // ev_tsrc[0] ? 32'h4000 : 32'd0
localparam [4:0] UI_TSSEG  = 5'd29;   // ev_k == 7'd40 ? GS : ev_k == 7'd41 ? FS : ev_k == 7'd42 ? DS : ES
localparam [4:0] UI_V      = 5'd30;   // u_iv
localparam [4:0] UD_0      = 5'd0;   // 32'd0
localparam [4:0] UD_5      = 5'd1;   // 32'd0 + 32'd5
localparam [4:0] UD_V      = 5'd2;   // u_dv
localparam [4:0] UD_D      = 5'd3;   // d_disp
localparam [4:0] UD_DA     = 5'd4;   // d_ad32 ? d_disp : { 16'd0, d_disp[15:0] }
localparam [4:0] UD_DOB    = 5'd5;   // d_disp + obytes
localparam [4:0] UD_D2     = 5'd6;   // d_disp + 32'd2
localparam [4:0] UD_TR     = 5'd7;   // dbase(tr_d)
localparam [4:0] UD_TR66   = 5'd8;   // dbase(tr_d) + 32'h66
localparam [4:0] UD_TRSP   = 5'd9;   // dbase(tr_d) + tss32 ? 32'd4 + { 27'd0, ev_ncpl, 3'b000 } : 32'd2 + { 28'd0, ev_ncpl, 2'b00 }
localparam [4:0] UD_TRSS   = 5'd10;   // dbase(tr_d) + tss32 ? 32'd8 + { 27'd0, ev_ncpl, 3'b000 } : 32'd4 + { 28'd0, ev_ncpl, 2'b00 }
localparam [4:0] UD_DSC    = 5'd11;   // dbase({ t[3], t[2] })
localparam [4:0] UD_DSC20  = 5'd12;   // dbase({ t[3], t[2] }) + 32'h20
localparam [4:0] UD_GTR    = 5'd13;   // gdtr_base + { 16'd0, tr_sel[15:3], 3'b101 }
localparam [4:0] UD_GT1    = 5'd14;   // gdtr_base + { 16'd0, t[1][15:3], 3'b101 }
localparam [4:0] UD_IDT8   = 5'd15;   // idtr_base + { 21'd0, ev_vec, 3'b000 }
localparam [4:0] UD_IDT4   = 5'd16;   // idtr_base + { 22'd0, ev_vec, 2'b00 }
localparam [4:0] UD_IDT4H  = 5'd17;   // idtr_base + { 22'd0, ev_vec, 2'b10 }

wire [1:0]  osz   = d_op32 ? SZ32 : SZ16;
wire [1:0]  bsz   = d_op[0] ? osz : SZ8;
wire [1:0]  ssz   = stack32 ? SZ32 : SZ16;
wire [31:0] obytes = d_op32 ? 32'd4 : 32'd2;
wire [31:0] nxt   = d_eip + { 27'd0, d_need };
// relative jump target: displacement in the immediate (sign-extended by its length), operand size wraps
wire [31:0] rel   = d_immlen == 3'd1 ? { {24{d_imm[7]}}, d_imm[7:0] } : d_immlen == 3'd2 ? { {16{d_imm[15]}}, d_imm[15:0] } : d_imm;
wire [31:0] jtgt  = d_op32 ? nxt + rel : { 16'd0, nxt[15:0] + rel[15:0] };
wire [31:0] simm8 = { {24{d_imm[7]}}, d_imm[7:0] };
// (T59) a D redirect's linear address for each target it can take, CS's base added beside the late choice
// (ev_vm -> micro-op decode -> u_last -> d_ipred -> the select -> one adder -> dr_lin was -0.96 ns at 58.8 MHz).
// dont_touch: without it synthesis shares the three adders again (one base: base + the select), as in T59b.
(* dont_touch = "true" *) wire [31:0] dr_l_fpt = dbase(sd[CS]) + d_fpt;
(* dont_touch = "true" *) wire [31:0] dr_l_j   = dbase(sd[CS]) + jtgt;
wire        rm_reg = d_mod == 2'b11;
// LOCK is allowed only on the read-modify-write forms with a memory destination (as core 1)
wire lock_ok = ~rm_reg && (
    (~d_2b && (d_op[7:6] == 2'b00 && d_op[2:1] == 2'b00 && d_op[5:3] != 3'd7)) ||
    (~d_2b && d_op[7:2] == 6'b100000 && d_rf != 3'd7) ||
    (~d_2b && (d_op == 8'h86 || d_op == 8'h87)) ||
    (~d_2b && (d_op == 8'hF6 || d_op == 8'hF7) && (d_rf == 3'd2 || d_rf == 3'd3)) ||
    (~d_2b && (d_op == 8'hFE || d_op == 8'hFF) && (d_rf == 3'd0 || d_rf == 3'd1)) ||
    (d_2b && (d_op == 8'hAB || d_op == 8'hB3 || d_op == 8'hBB || d_op == 8'hB0 || d_op == 8'hB1 || d_op == 8'hC0 || d_op == 8'hC1)) ||
    (d_2b && d_op == 8'hBA && d_rf >= 3'd5));
// ENTER: level, the micro-op numbers of the nesting loop's end and the last micro-op, the loop phase
wire [4:0]  en_lvl      = d_imm2[4:0];
// (T55) registered a cycle after d_imm2 arrives: the times-3 adder and the compare with d_k were in front of the whole
// micro-op decode (d_imm2 -> u_ds -> u_disp's adder -> a_disp, -0.45 ns at 55 MHz). Used from d_k = 2 on, at least two
// cycles after D took the instruction; at d_k 0 / 1, u_last = (d_k == en_last) is false for any old value (en_last >= 3).
reg  [6:0]  en_loop_end, en_last;
always @(posedge clk) begin
    en_loop_end <= 7'd2 + (en_lvl == 5'd0 ? 7'd0 : 7'd3 * ({ 2'd0, en_lvl } - 7'd1));
    en_last     <= 7'd3 + (en_lvl == 5'd0 ? 7'd0 : 7'd3 * ({ 2'd0, en_lvl } - 7'd1) + 7'd1);
end
wire [6:0]  en_rel      = d_k - 7'd2;
wire [1:0]  en_ph       = en_rel % 7'd3;
// strings: the operation, REP, the element's micro-op index, the last micro-op's index
wire [2:0]  str_op  = (d_op == 8'hA4 || d_op == 8'hA5) ? 3'd0 : (d_op == 8'hA6 || d_op == 8'hA7) ? 3'd1 :
                      (d_op == 8'hAA || d_op == 8'hAB) ? 3'd2 : (d_op == 8'hAC || d_op == 8'hAD) ? 3'd3 :
                      (d_op == 8'hAE || d_op == 8'hAF) ? 3'd4 : (d_op == 8'h6C || d_op == 8'h6D) ? 3'd5 : 3'd6;
wire        str_rep = d_rep || d_repne;
wire        str_cmp = str_op == 3'd1 || str_op == 3'd4;
wire [6:0]  str_n   = str_op == 3'd0 ? 7'd2 : str_op == 3'd1 ? 7'd5 : str_op == 3'd4 ? 7'd3 : (str_op == 3'd5 || str_op == 3'd6) ? 7'd3 : 7'd1;
wire        is_io   = ~d_2b && (d_op[7:2] == 6'b111001 || d_op[7:2] == 6'b111011 || d_op[7:2] == 6'b011011);   // E4-E7 EC-EF 6C-6F
wire        io_need = cr0_pe && (f_vm || cpl > f_iopl) && is_io && ~ev_pend;
wire [6:0]  d_kx    = io_need ? d_k - 7'd4 : d_k;                 // the operation's own micro-op number
wire [6:0]  str_e   = str_rep ? d_kx - 7'd1 : d_kx;                // element micro-op index
wire [6:0]  str_last = str_rep ? str_n + 7'd1 : str_n - 7'd1;
// (C10) REP MOVSB in dword runs: at the REP's start (its first micro-op, the pipeline drained) D reads ECX / ESI / EDI,
// DF and the segments and takes the number of 4-byte steps both pointers make without crossing a page, a 64 KB wrap
// (16-bit addresses) or a segment limit (d_mvn, 0 = none). The elements are then dword moves and the REP end steps
// ECX by 4; after the run D ends the loop, W's REP end goes back to the same EIP (ECX not 0) and the REP decides
// again - the next page, or bytes for the last 0-3. A run never crosses a page, so a fault can only come from its
// first element, with ESI / EDI / ECX / CR2 as a byte copy reports them. Not backwards, not with the destination 1-3
// bytes ahead of the source (byte replication), not with an expand-down segment. C10_NO_MOVSB4: off.
wire        d_mvsb = ~d_2b && d_op == 8'hA4 && str_rep && ~ev_pend;
reg  [1:0]  mv_st;                      // 0 not decided, 1 inputs captured, 3 half way (T59), 2 decided (d_mv4, d_mvn)
reg         d_mv4;
reg  [10:0] d_mvn;                      // dword elements left in this run
reg  [31:0] mv_ls, mv_ld, mv_cx, mv_si, mv_di, mv_lims, mv_limd;
reg         mv_df, mv_ed, mv_a32;

`include "c2_uops.vh"   // the micro-op generator (shared with core 3)
(* dont_touch = "true" *) wire [31:0] ud_dob   = d_disp + obytes;
(* dont_touch = "true" *) wire [31:0] ud_d2    = d_disp + 32'd2;
(* dont_touch = "true" *) wire [31:0] ud_tr66  = dbase(tr_d) + 32'h66;
(* dont_touch = "true" *) wire [31:0] ud_trsp  = dbase(tr_d) + (tss32 ? 32'd4 + { 27'd0, ev_ncpl, 3'b000 } : 32'd2 + { 28'd0, ev_ncpl, 2'b00 });
(* dont_touch = "true" *) wire [31:0] ud_trss  = dbase(tr_d) + (tss32 ? 32'd8 + { 27'd0, ev_ncpl, 3'b000 } : 32'd4 + { 28'd0, ev_ncpl, 2'b00 });
(* dont_touch = "true" *) wire [31:0] ud_dsc20 = dbase({ t[3], t[2] }) + 32'h20;
(* dont_touch = "true" *) wire [31:0] ud_gtr   = gdtr_base + { 16'd0, tr_sel[15:3], 3'b101 };
(* dont_touch = "true" *) wire [31:0] ud_gt1   = gdtr_base + { 16'd0, t[1][15:3], 3'b101 };
(* dont_touch = "true" *) wire [31:0] ud_idt8  = idtr_base + { 21'd0, ev_vec, 3'b000 };
(* dont_touch = "true" *) wire [31:0] ud_idt4  = idtr_base + { 22'd0, ev_vec, 2'b00 };
(* dont_touch = "true" *) wire [31:0] ud_idt4h = idtr_base + { 22'd0, ev_vec, 2'b10 };
always @(*) begin
    case(u_is)
    UI_IMM   : u_imm = d_imm;
    UI_0     : u_imm = 32'd0;
    UI_1     : u_imm = 32'd1;
    UI_3     : u_imm = 32'd3;
    UI_4     : u_imm = 32'd4;
    UI_IMM8  : u_imm = { 24'd0, d_imm[7:0] };
    UI_SIMM8 : u_imm = simm8;
    UI_IMM2  : u_imm = { 16'd0, d_imm2 };
    UI_IMMOP : u_imm = d_op32 ? d_imm : { 16'd0, d_imm[15:0] };
    UI_NIMM16: u_imm = 32'd0 - { 16'd0, d_imm[15:0] };
    UI_C2    : u_imm = d_op == 8'hC2 ? { 16'd0, d_imm[15:0] } : 32'd0;
    UI_CA    : u_imm = d_op == 8'hCA ? { 16'd0, d_imm[15:0] } : 32'd0;
    UI_54    : u_imm = d_op[3] ? 32'd5 : 32'd4;
    UI_OP53  : u_imm = { 29'd0, d_op[5:3] };
    UI_MODRM : u_imm = { 21'd0, d_op[2:0], d_mod, d_rf, d_rm };
    UI_NOB   : u_imm = 32'd0 - obytes;
    UI_NXT   : u_imm = nxt;
    UI_RET   : u_imm = ev_ret;
    UI_ERR   : u_imm = { 16'd0, ev_err };
    UI_VEC   : u_imm = { 24'd0, ev_vec };
    UI_NCPL  : u_imm = { 30'd0, ev_ncpl };
    UI_T1RPL : u_imm = { 30'd0, t[1][1:0] };
    UI_T4RPL : u_imm = { 30'd0, t[4][1:0] };
    UI_T2HI  : u_imm = { 16'd0, t[2][31:16] };
    UI_T3AR  : u_imm = { 24'd0, t[3][15:8] | 8'h02 };
    UI_TRAR  : u_imm = { 24'd0, tr_d[47:40] & 8'hFD };
    UI_TRSEL : u_imm = { 16'd0, tr_sel };
    UI_EFL   : u_imm = eflags & ~(ev_tsrc == 2'd2 ? 32'h4000 : 32'd0);
    UI_NT    : u_imm = ev_tsrc[0] ? 32'h4000 : 32'd0;
    UI_TSSEG : u_imm = ev_k == 7'd40 ? GS : ev_k == 7'd41 ? FS : ev_k == 7'd42 ? DS : ES;
    UI_V     : u_imm = u_iv;
    default:   u_imm = 32'd0;
    endcase
    case(u_ds)                                          // (T59) the sums are ud_* below: only the select is late
    UD_0     : u_disp = 32'd0;
    UD_5     : u_disp = 32'd5;
    UD_V     : u_disp = u_dv;
    UD_D     : u_disp = d_disp;
    UD_DA    : u_disp = d_ad32 ? d_disp : { 16'd0, d_disp[15:0] };
    UD_DOB   : u_disp = ud_dob;
    UD_D2    : u_disp = ud_d2;
    UD_TR    : u_disp = dbase(tr_d);
    UD_TR66  : u_disp = ud_tr66;
    UD_TRSP  : u_disp = ud_trsp;
    UD_TRSS  : u_disp = ud_trss;
    UD_DSC   : u_disp = dbase({ t[3], t[2] });
    UD_DSC20 : u_disp = ud_dsc20;
    UD_GTR   : u_disp = ud_gtr;
    UD_GT1   : u_disp = ud_gt1;
    UD_IDT8  : u_disp = ud_idt8;
    UD_IDT4  : u_disp = ud_idt4;
    UD_IDT4H : u_disp = ud_idt4h;
    default:   u_disp = 32'd0;
    endcase
    case(u_ts)
    UT_NXT   : u_tgt = nxt;
    UT_J     : u_tgt = jtgt;
    UT_IMMOP : u_tgt = d_op32 ? d_imm : { 16'd0, d_imm[15:0] };
    UT_T5    : u_tgt = t[5];
    UT_EIP0  : u_tgt = ev_eip0;
    UT_EIP   : u_tgt = d_eip;
    default:   u_tgt = nxt;
    endcase
end
wire d_split = u_split;                                 // the first of the two: D stays on this micro-op
// protected-mode event micro-op number: same level 0 1 2 3 4 5 6 [7] 8 9; inner level 0 1 2 3, 20-26 (the stack
// switch), [40-43: from V86, GS FS DS ES], 27 28 (old SS ESP), 4 5 6 [7] 8, [44: from V86, null DS ES FS GS], 29 (the CS
// descriptor again), 9 - [7] the error code, if any
function [6:0] ev_canon(input inner, input he, input vm, input [6:0] k);
    reg [6:0] r;
    begin
        if(~inner) ev_canon = k <= 7'd6 ? k : (he ? k : k + 7'd1);
        else if(k <= 7'd3) ev_canon = k;
        else if(k <= 7'd10) ev_canon = k + 7'd16;                                  // 20-26
        else begin
            r = k - 7'd11;
            if(~vm) r = r + 7'd4;                                                  // (no 40-43)
            if(r <= 7'd3) ev_canon = 7'd40 + r;                                    // 40-43
            else if(r <= 7'd5) ev_canon = 7'd23 + r;                               // 27 28
            else begin
                r = r - 7'd6;                                                      // 4 5 6 [7] 8 [44] 29 9
                if(~he && r >= 7'd3) r = r + 7'd1;
                if(~vm && r >= 7'd5) r = r + 7'd1;
                ev_canon = r <= 7'd4 ? r + 7'd4 : r == 7'd5 ? 7'd44 : r == 7'd6 ? 7'd29 : 7'd9;
            end
        end
    end
endfunction
// (T59) ev_canon as its truth table (generated from the function above; 10 register bits in): the function's chain of
// adds and compares was 6 LUT levels at the front of the micro-op decode (ev_vm -> ... -> a_disp / dr_lin, the worst
// paths at 58.8 MHz); a table is 2-3. The simulation check below compares the two.
reg [6:0] ev_k;
always @(*) begin
    case({ ev_inner, ev_haserr, ev_vm, d_k })
    10'd0: ev_k = 7'd0;
    10'd1: ev_k = 7'd1;
    10'd2: ev_k = 7'd2;
    10'd3: ev_k = 7'd3;
    10'd4: ev_k = 7'd4;
    10'd5: ev_k = 7'd5;
    10'd6: ev_k = 7'd6;
    10'd7: ev_k = 7'd8;
    10'd8: ev_k = 7'd9;
    10'd9: ev_k = 7'd10;
    10'd10: ev_k = 7'd11;
    10'd11: ev_k = 7'd12;
    10'd12: ev_k = 7'd13;
    10'd13: ev_k = 7'd14;
    10'd14: ev_k = 7'd15;
    10'd15: ev_k = 7'd16;
    10'd16: ev_k = 7'd17;
    10'd17: ev_k = 7'd18;
    10'd18: ev_k = 7'd19;
    10'd19: ev_k = 7'd20;
    10'd20: ev_k = 7'd21;
    10'd21: ev_k = 7'd22;
    10'd22: ev_k = 7'd23;
    10'd23: ev_k = 7'd24;
    10'd24: ev_k = 7'd25;
    10'd25: ev_k = 7'd26;
    10'd26: ev_k = 7'd27;
    10'd27: ev_k = 7'd28;
    10'd28: ev_k = 7'd29;
    10'd29: ev_k = 7'd30;
    10'd30: ev_k = 7'd31;
    10'd31: ev_k = 7'd32;
    10'd32: ev_k = 7'd33;
    10'd33: ev_k = 7'd34;
    10'd34: ev_k = 7'd35;
    10'd35: ev_k = 7'd36;
    10'd36: ev_k = 7'd37;
    10'd37: ev_k = 7'd38;
    10'd38: ev_k = 7'd39;
    10'd39: ev_k = 7'd40;
    10'd40: ev_k = 7'd41;
    10'd41: ev_k = 7'd42;
    10'd42: ev_k = 7'd43;
    10'd43: ev_k = 7'd44;
    10'd44: ev_k = 7'd45;
    10'd45: ev_k = 7'd46;
    10'd46: ev_k = 7'd47;
    10'd47: ev_k = 7'd48;
    10'd48: ev_k = 7'd49;
    10'd49: ev_k = 7'd50;
    10'd50: ev_k = 7'd51;
    10'd51: ev_k = 7'd52;
    10'd52: ev_k = 7'd53;
    10'd53: ev_k = 7'd54;
    10'd54: ev_k = 7'd55;
    10'd55: ev_k = 7'd56;
    10'd56: ev_k = 7'd57;
    10'd57: ev_k = 7'd58;
    10'd58: ev_k = 7'd59;
    10'd59: ev_k = 7'd60;
    10'd60: ev_k = 7'd61;
    10'd61: ev_k = 7'd62;
    10'd62: ev_k = 7'd63;
    10'd63: ev_k = 7'd64;
    10'd64: ev_k = 7'd65;
    10'd65: ev_k = 7'd66;
    10'd66: ev_k = 7'd67;
    10'd67: ev_k = 7'd68;
    10'd68: ev_k = 7'd69;
    10'd69: ev_k = 7'd70;
    10'd70: ev_k = 7'd71;
    10'd71: ev_k = 7'd72;
    10'd72: ev_k = 7'd73;
    10'd73: ev_k = 7'd74;
    10'd74: ev_k = 7'd75;
    10'd75: ev_k = 7'd76;
    10'd76: ev_k = 7'd77;
    10'd77: ev_k = 7'd78;
    10'd78: ev_k = 7'd79;
    10'd79: ev_k = 7'd80;
    10'd80: ev_k = 7'd81;
    10'd81: ev_k = 7'd82;
    10'd82: ev_k = 7'd83;
    10'd83: ev_k = 7'd84;
    10'd84: ev_k = 7'd85;
    10'd85: ev_k = 7'd86;
    10'd86: ev_k = 7'd87;
    10'd87: ev_k = 7'd88;
    10'd88: ev_k = 7'd89;
    10'd89: ev_k = 7'd90;
    10'd90: ev_k = 7'd91;
    10'd91: ev_k = 7'd92;
    10'd92: ev_k = 7'd93;
    10'd93: ev_k = 7'd94;
    10'd94: ev_k = 7'd95;
    10'd95: ev_k = 7'd96;
    10'd96: ev_k = 7'd97;
    10'd97: ev_k = 7'd98;
    10'd98: ev_k = 7'd99;
    10'd99: ev_k = 7'd100;
    10'd100: ev_k = 7'd101;
    10'd101: ev_k = 7'd102;
    10'd102: ev_k = 7'd103;
    10'd103: ev_k = 7'd104;
    10'd104: ev_k = 7'd105;
    10'd105: ev_k = 7'd106;
    10'd106: ev_k = 7'd107;
    10'd107: ev_k = 7'd108;
    10'd108: ev_k = 7'd109;
    10'd109: ev_k = 7'd110;
    10'd110: ev_k = 7'd111;
    10'd111: ev_k = 7'd112;
    10'd112: ev_k = 7'd113;
    10'd113: ev_k = 7'd114;
    10'd114: ev_k = 7'd115;
    10'd115: ev_k = 7'd116;
    10'd116: ev_k = 7'd117;
    10'd117: ev_k = 7'd118;
    10'd118: ev_k = 7'd119;
    10'd119: ev_k = 7'd120;
    10'd120: ev_k = 7'd121;
    10'd121: ev_k = 7'd122;
    10'd122: ev_k = 7'd123;
    10'd123: ev_k = 7'd124;
    10'd124: ev_k = 7'd125;
    10'd125: ev_k = 7'd126;
    10'd126: ev_k = 7'd127;
    10'd127: ev_k = 7'd0;
    10'd128: ev_k = 7'd0;
    10'd129: ev_k = 7'd1;
    10'd130: ev_k = 7'd2;
    10'd131: ev_k = 7'd3;
    10'd132: ev_k = 7'd4;
    10'd133: ev_k = 7'd5;
    10'd134: ev_k = 7'd6;
    10'd135: ev_k = 7'd8;
    10'd136: ev_k = 7'd9;
    10'd137: ev_k = 7'd10;
    10'd138: ev_k = 7'd11;
    10'd139: ev_k = 7'd12;
    10'd140: ev_k = 7'd13;
    10'd141: ev_k = 7'd14;
    10'd142: ev_k = 7'd15;
    10'd143: ev_k = 7'd16;
    10'd144: ev_k = 7'd17;
    10'd145: ev_k = 7'd18;
    10'd146: ev_k = 7'd19;
    10'd147: ev_k = 7'd20;
    10'd148: ev_k = 7'd21;
    10'd149: ev_k = 7'd22;
    10'd150: ev_k = 7'd23;
    10'd151: ev_k = 7'd24;
    10'd152: ev_k = 7'd25;
    10'd153: ev_k = 7'd26;
    10'd154: ev_k = 7'd27;
    10'd155: ev_k = 7'd28;
    10'd156: ev_k = 7'd29;
    10'd157: ev_k = 7'd30;
    10'd158: ev_k = 7'd31;
    10'd159: ev_k = 7'd32;
    10'd160: ev_k = 7'd33;
    10'd161: ev_k = 7'd34;
    10'd162: ev_k = 7'd35;
    10'd163: ev_k = 7'd36;
    10'd164: ev_k = 7'd37;
    10'd165: ev_k = 7'd38;
    10'd166: ev_k = 7'd39;
    10'd167: ev_k = 7'd40;
    10'd168: ev_k = 7'd41;
    10'd169: ev_k = 7'd42;
    10'd170: ev_k = 7'd43;
    10'd171: ev_k = 7'd44;
    10'd172: ev_k = 7'd45;
    10'd173: ev_k = 7'd46;
    10'd174: ev_k = 7'd47;
    10'd175: ev_k = 7'd48;
    10'd176: ev_k = 7'd49;
    10'd177: ev_k = 7'd50;
    10'd178: ev_k = 7'd51;
    10'd179: ev_k = 7'd52;
    10'd180: ev_k = 7'd53;
    10'd181: ev_k = 7'd54;
    10'd182: ev_k = 7'd55;
    10'd183: ev_k = 7'd56;
    10'd184: ev_k = 7'd57;
    10'd185: ev_k = 7'd58;
    10'd186: ev_k = 7'd59;
    10'd187: ev_k = 7'd60;
    10'd188: ev_k = 7'd61;
    10'd189: ev_k = 7'd62;
    10'd190: ev_k = 7'd63;
    10'd191: ev_k = 7'd64;
    10'd192: ev_k = 7'd65;
    10'd193: ev_k = 7'd66;
    10'd194: ev_k = 7'd67;
    10'd195: ev_k = 7'd68;
    10'd196: ev_k = 7'd69;
    10'd197: ev_k = 7'd70;
    10'd198: ev_k = 7'd71;
    10'd199: ev_k = 7'd72;
    10'd200: ev_k = 7'd73;
    10'd201: ev_k = 7'd74;
    10'd202: ev_k = 7'd75;
    10'd203: ev_k = 7'd76;
    10'd204: ev_k = 7'd77;
    10'd205: ev_k = 7'd78;
    10'd206: ev_k = 7'd79;
    10'd207: ev_k = 7'd80;
    10'd208: ev_k = 7'd81;
    10'd209: ev_k = 7'd82;
    10'd210: ev_k = 7'd83;
    10'd211: ev_k = 7'd84;
    10'd212: ev_k = 7'd85;
    10'd213: ev_k = 7'd86;
    10'd214: ev_k = 7'd87;
    10'd215: ev_k = 7'd88;
    10'd216: ev_k = 7'd89;
    10'd217: ev_k = 7'd90;
    10'd218: ev_k = 7'd91;
    10'd219: ev_k = 7'd92;
    10'd220: ev_k = 7'd93;
    10'd221: ev_k = 7'd94;
    10'd222: ev_k = 7'd95;
    10'd223: ev_k = 7'd96;
    10'd224: ev_k = 7'd97;
    10'd225: ev_k = 7'd98;
    10'd226: ev_k = 7'd99;
    10'd227: ev_k = 7'd100;
    10'd228: ev_k = 7'd101;
    10'd229: ev_k = 7'd102;
    10'd230: ev_k = 7'd103;
    10'd231: ev_k = 7'd104;
    10'd232: ev_k = 7'd105;
    10'd233: ev_k = 7'd106;
    10'd234: ev_k = 7'd107;
    10'd235: ev_k = 7'd108;
    10'd236: ev_k = 7'd109;
    10'd237: ev_k = 7'd110;
    10'd238: ev_k = 7'd111;
    10'd239: ev_k = 7'd112;
    10'd240: ev_k = 7'd113;
    10'd241: ev_k = 7'd114;
    10'd242: ev_k = 7'd115;
    10'd243: ev_k = 7'd116;
    10'd244: ev_k = 7'd117;
    10'd245: ev_k = 7'd118;
    10'd246: ev_k = 7'd119;
    10'd247: ev_k = 7'd120;
    10'd248: ev_k = 7'd121;
    10'd249: ev_k = 7'd122;
    10'd250: ev_k = 7'd123;
    10'd251: ev_k = 7'd124;
    10'd252: ev_k = 7'd125;
    10'd253: ev_k = 7'd126;
    10'd254: ev_k = 7'd127;
    10'd255: ev_k = 7'd0;
    10'd256: ev_k = 7'd0;
    10'd257: ev_k = 7'd1;
    10'd258: ev_k = 7'd2;
    10'd259: ev_k = 7'd3;
    10'd260: ev_k = 7'd4;
    10'd261: ev_k = 7'd5;
    10'd262: ev_k = 7'd6;
    10'd263: ev_k = 7'd7;
    10'd264: ev_k = 7'd8;
    10'd265: ev_k = 7'd9;
    10'd266: ev_k = 7'd10;
    10'd267: ev_k = 7'd11;
    10'd268: ev_k = 7'd12;
    10'd269: ev_k = 7'd13;
    10'd270: ev_k = 7'd14;
    10'd271: ev_k = 7'd15;
    10'd272: ev_k = 7'd16;
    10'd273: ev_k = 7'd17;
    10'd274: ev_k = 7'd18;
    10'd275: ev_k = 7'd19;
    10'd276: ev_k = 7'd20;
    10'd277: ev_k = 7'd21;
    10'd278: ev_k = 7'd22;
    10'd279: ev_k = 7'd23;
    10'd280: ev_k = 7'd24;
    10'd281: ev_k = 7'd25;
    10'd282: ev_k = 7'd26;
    10'd283: ev_k = 7'd27;
    10'd284: ev_k = 7'd28;
    10'd285: ev_k = 7'd29;
    10'd286: ev_k = 7'd30;
    10'd287: ev_k = 7'd31;
    10'd288: ev_k = 7'd32;
    10'd289: ev_k = 7'd33;
    10'd290: ev_k = 7'd34;
    10'd291: ev_k = 7'd35;
    10'd292: ev_k = 7'd36;
    10'd293: ev_k = 7'd37;
    10'd294: ev_k = 7'd38;
    10'd295: ev_k = 7'd39;
    10'd296: ev_k = 7'd40;
    10'd297: ev_k = 7'd41;
    10'd298: ev_k = 7'd42;
    10'd299: ev_k = 7'd43;
    10'd300: ev_k = 7'd44;
    10'd301: ev_k = 7'd45;
    10'd302: ev_k = 7'd46;
    10'd303: ev_k = 7'd47;
    10'd304: ev_k = 7'd48;
    10'd305: ev_k = 7'd49;
    10'd306: ev_k = 7'd50;
    10'd307: ev_k = 7'd51;
    10'd308: ev_k = 7'd52;
    10'd309: ev_k = 7'd53;
    10'd310: ev_k = 7'd54;
    10'd311: ev_k = 7'd55;
    10'd312: ev_k = 7'd56;
    10'd313: ev_k = 7'd57;
    10'd314: ev_k = 7'd58;
    10'd315: ev_k = 7'd59;
    10'd316: ev_k = 7'd60;
    10'd317: ev_k = 7'd61;
    10'd318: ev_k = 7'd62;
    10'd319: ev_k = 7'd63;
    10'd320: ev_k = 7'd64;
    10'd321: ev_k = 7'd65;
    10'd322: ev_k = 7'd66;
    10'd323: ev_k = 7'd67;
    10'd324: ev_k = 7'd68;
    10'd325: ev_k = 7'd69;
    10'd326: ev_k = 7'd70;
    10'd327: ev_k = 7'd71;
    10'd328: ev_k = 7'd72;
    10'd329: ev_k = 7'd73;
    10'd330: ev_k = 7'd74;
    10'd331: ev_k = 7'd75;
    10'd332: ev_k = 7'd76;
    10'd333: ev_k = 7'd77;
    10'd334: ev_k = 7'd78;
    10'd335: ev_k = 7'd79;
    10'd336: ev_k = 7'd80;
    10'd337: ev_k = 7'd81;
    10'd338: ev_k = 7'd82;
    10'd339: ev_k = 7'd83;
    10'd340: ev_k = 7'd84;
    10'd341: ev_k = 7'd85;
    10'd342: ev_k = 7'd86;
    10'd343: ev_k = 7'd87;
    10'd344: ev_k = 7'd88;
    10'd345: ev_k = 7'd89;
    10'd346: ev_k = 7'd90;
    10'd347: ev_k = 7'd91;
    10'd348: ev_k = 7'd92;
    10'd349: ev_k = 7'd93;
    10'd350: ev_k = 7'd94;
    10'd351: ev_k = 7'd95;
    10'd352: ev_k = 7'd96;
    10'd353: ev_k = 7'd97;
    10'd354: ev_k = 7'd98;
    10'd355: ev_k = 7'd99;
    10'd356: ev_k = 7'd100;
    10'd357: ev_k = 7'd101;
    10'd358: ev_k = 7'd102;
    10'd359: ev_k = 7'd103;
    10'd360: ev_k = 7'd104;
    10'd361: ev_k = 7'd105;
    10'd362: ev_k = 7'd106;
    10'd363: ev_k = 7'd107;
    10'd364: ev_k = 7'd108;
    10'd365: ev_k = 7'd109;
    10'd366: ev_k = 7'd110;
    10'd367: ev_k = 7'd111;
    10'd368: ev_k = 7'd112;
    10'd369: ev_k = 7'd113;
    10'd370: ev_k = 7'd114;
    10'd371: ev_k = 7'd115;
    10'd372: ev_k = 7'd116;
    10'd373: ev_k = 7'd117;
    10'd374: ev_k = 7'd118;
    10'd375: ev_k = 7'd119;
    10'd376: ev_k = 7'd120;
    10'd377: ev_k = 7'd121;
    10'd378: ev_k = 7'd122;
    10'd379: ev_k = 7'd123;
    10'd380: ev_k = 7'd124;
    10'd381: ev_k = 7'd125;
    10'd382: ev_k = 7'd126;
    10'd383: ev_k = 7'd127;
    10'd384: ev_k = 7'd0;
    10'd385: ev_k = 7'd1;
    10'd386: ev_k = 7'd2;
    10'd387: ev_k = 7'd3;
    10'd388: ev_k = 7'd4;
    10'd389: ev_k = 7'd5;
    10'd390: ev_k = 7'd6;
    10'd391: ev_k = 7'd7;
    10'd392: ev_k = 7'd8;
    10'd393: ev_k = 7'd9;
    10'd394: ev_k = 7'd10;
    10'd395: ev_k = 7'd11;
    10'd396: ev_k = 7'd12;
    10'd397: ev_k = 7'd13;
    10'd398: ev_k = 7'd14;
    10'd399: ev_k = 7'd15;
    10'd400: ev_k = 7'd16;
    10'd401: ev_k = 7'd17;
    10'd402: ev_k = 7'd18;
    10'd403: ev_k = 7'd19;
    10'd404: ev_k = 7'd20;
    10'd405: ev_k = 7'd21;
    10'd406: ev_k = 7'd22;
    10'd407: ev_k = 7'd23;
    10'd408: ev_k = 7'd24;
    10'd409: ev_k = 7'd25;
    10'd410: ev_k = 7'd26;
    10'd411: ev_k = 7'd27;
    10'd412: ev_k = 7'd28;
    10'd413: ev_k = 7'd29;
    10'd414: ev_k = 7'd30;
    10'd415: ev_k = 7'd31;
    10'd416: ev_k = 7'd32;
    10'd417: ev_k = 7'd33;
    10'd418: ev_k = 7'd34;
    10'd419: ev_k = 7'd35;
    10'd420: ev_k = 7'd36;
    10'd421: ev_k = 7'd37;
    10'd422: ev_k = 7'd38;
    10'd423: ev_k = 7'd39;
    10'd424: ev_k = 7'd40;
    10'd425: ev_k = 7'd41;
    10'd426: ev_k = 7'd42;
    10'd427: ev_k = 7'd43;
    10'd428: ev_k = 7'd44;
    10'd429: ev_k = 7'd45;
    10'd430: ev_k = 7'd46;
    10'd431: ev_k = 7'd47;
    10'd432: ev_k = 7'd48;
    10'd433: ev_k = 7'd49;
    10'd434: ev_k = 7'd50;
    10'd435: ev_k = 7'd51;
    10'd436: ev_k = 7'd52;
    10'd437: ev_k = 7'd53;
    10'd438: ev_k = 7'd54;
    10'd439: ev_k = 7'd55;
    10'd440: ev_k = 7'd56;
    10'd441: ev_k = 7'd57;
    10'd442: ev_k = 7'd58;
    10'd443: ev_k = 7'd59;
    10'd444: ev_k = 7'd60;
    10'd445: ev_k = 7'd61;
    10'd446: ev_k = 7'd62;
    10'd447: ev_k = 7'd63;
    10'd448: ev_k = 7'd64;
    10'd449: ev_k = 7'd65;
    10'd450: ev_k = 7'd66;
    10'd451: ev_k = 7'd67;
    10'd452: ev_k = 7'd68;
    10'd453: ev_k = 7'd69;
    10'd454: ev_k = 7'd70;
    10'd455: ev_k = 7'd71;
    10'd456: ev_k = 7'd72;
    10'd457: ev_k = 7'd73;
    10'd458: ev_k = 7'd74;
    10'd459: ev_k = 7'd75;
    10'd460: ev_k = 7'd76;
    10'd461: ev_k = 7'd77;
    10'd462: ev_k = 7'd78;
    10'd463: ev_k = 7'd79;
    10'd464: ev_k = 7'd80;
    10'd465: ev_k = 7'd81;
    10'd466: ev_k = 7'd82;
    10'd467: ev_k = 7'd83;
    10'd468: ev_k = 7'd84;
    10'd469: ev_k = 7'd85;
    10'd470: ev_k = 7'd86;
    10'd471: ev_k = 7'd87;
    10'd472: ev_k = 7'd88;
    10'd473: ev_k = 7'd89;
    10'd474: ev_k = 7'd90;
    10'd475: ev_k = 7'd91;
    10'd476: ev_k = 7'd92;
    10'd477: ev_k = 7'd93;
    10'd478: ev_k = 7'd94;
    10'd479: ev_k = 7'd95;
    10'd480: ev_k = 7'd96;
    10'd481: ev_k = 7'd97;
    10'd482: ev_k = 7'd98;
    10'd483: ev_k = 7'd99;
    10'd484: ev_k = 7'd100;
    10'd485: ev_k = 7'd101;
    10'd486: ev_k = 7'd102;
    10'd487: ev_k = 7'd103;
    10'd488: ev_k = 7'd104;
    10'd489: ev_k = 7'd105;
    10'd490: ev_k = 7'd106;
    10'd491: ev_k = 7'd107;
    10'd492: ev_k = 7'd108;
    10'd493: ev_k = 7'd109;
    10'd494: ev_k = 7'd110;
    10'd495: ev_k = 7'd111;
    10'd496: ev_k = 7'd112;
    10'd497: ev_k = 7'd113;
    10'd498: ev_k = 7'd114;
    10'd499: ev_k = 7'd115;
    10'd500: ev_k = 7'd116;
    10'd501: ev_k = 7'd117;
    10'd502: ev_k = 7'd118;
    10'd503: ev_k = 7'd119;
    10'd504: ev_k = 7'd120;
    10'd505: ev_k = 7'd121;
    10'd506: ev_k = 7'd122;
    10'd507: ev_k = 7'd123;
    10'd508: ev_k = 7'd124;
    10'd509: ev_k = 7'd125;
    10'd510: ev_k = 7'd126;
    10'd511: ev_k = 7'd127;
    10'd512: ev_k = 7'd0;
    10'd513: ev_k = 7'd1;
    10'd514: ev_k = 7'd2;
    10'd515: ev_k = 7'd3;
    10'd516: ev_k = 7'd20;
    10'd517: ev_k = 7'd21;
    10'd518: ev_k = 7'd22;
    10'd519: ev_k = 7'd23;
    10'd520: ev_k = 7'd24;
    10'd521: ev_k = 7'd25;
    10'd522: ev_k = 7'd26;
    10'd523: ev_k = 7'd27;
    10'd524: ev_k = 7'd28;
    10'd525: ev_k = 7'd4;
    10'd526: ev_k = 7'd5;
    10'd527: ev_k = 7'd6;
    10'd528: ev_k = 7'd8;
    10'd529: ev_k = 7'd29;
    10'd530: ev_k = 7'd9;
    10'd531: ev_k = 7'd9;
    10'd532: ev_k = 7'd9;
    10'd533: ev_k = 7'd9;
    10'd534: ev_k = 7'd9;
    10'd535: ev_k = 7'd9;
    10'd536: ev_k = 7'd9;
    10'd537: ev_k = 7'd9;
    10'd538: ev_k = 7'd9;
    10'd539: ev_k = 7'd9;
    10'd540: ev_k = 7'd9;
    10'd541: ev_k = 7'd9;
    10'd542: ev_k = 7'd9;
    10'd543: ev_k = 7'd9;
    10'd544: ev_k = 7'd9;
    10'd545: ev_k = 7'd9;
    10'd546: ev_k = 7'd9;
    10'd547: ev_k = 7'd9;
    10'd548: ev_k = 7'd9;
    10'd549: ev_k = 7'd9;
    10'd550: ev_k = 7'd9;
    10'd551: ev_k = 7'd9;
    10'd552: ev_k = 7'd9;
    10'd553: ev_k = 7'd9;
    10'd554: ev_k = 7'd9;
    10'd555: ev_k = 7'd9;
    10'd556: ev_k = 7'd9;
    10'd557: ev_k = 7'd9;
    10'd558: ev_k = 7'd9;
    10'd559: ev_k = 7'd9;
    10'd560: ev_k = 7'd9;
    10'd561: ev_k = 7'd9;
    10'd562: ev_k = 7'd9;
    10'd563: ev_k = 7'd9;
    10'd564: ev_k = 7'd9;
    10'd565: ev_k = 7'd9;
    10'd566: ev_k = 7'd9;
    10'd567: ev_k = 7'd9;
    10'd568: ev_k = 7'd9;
    10'd569: ev_k = 7'd9;
    10'd570: ev_k = 7'd9;
    10'd571: ev_k = 7'd9;
    10'd572: ev_k = 7'd9;
    10'd573: ev_k = 7'd9;
    10'd574: ev_k = 7'd9;
    10'd575: ev_k = 7'd9;
    10'd576: ev_k = 7'd9;
    10'd577: ev_k = 7'd9;
    10'd578: ev_k = 7'd9;
    10'd579: ev_k = 7'd9;
    10'd580: ev_k = 7'd9;
    10'd581: ev_k = 7'd9;
    10'd582: ev_k = 7'd9;
    10'd583: ev_k = 7'd9;
    10'd584: ev_k = 7'd9;
    10'd585: ev_k = 7'd9;
    10'd586: ev_k = 7'd9;
    10'd587: ev_k = 7'd9;
    10'd588: ev_k = 7'd9;
    10'd589: ev_k = 7'd9;
    10'd590: ev_k = 7'd9;
    10'd591: ev_k = 7'd9;
    10'd592: ev_k = 7'd9;
    10'd593: ev_k = 7'd9;
    10'd594: ev_k = 7'd9;
    10'd595: ev_k = 7'd9;
    10'd596: ev_k = 7'd9;
    10'd597: ev_k = 7'd9;
    10'd598: ev_k = 7'd9;
    10'd599: ev_k = 7'd9;
    10'd600: ev_k = 7'd9;
    10'd601: ev_k = 7'd9;
    10'd602: ev_k = 7'd9;
    10'd603: ev_k = 7'd9;
    10'd604: ev_k = 7'd9;
    10'd605: ev_k = 7'd9;
    10'd606: ev_k = 7'd9;
    10'd607: ev_k = 7'd9;
    10'd608: ev_k = 7'd9;
    10'd609: ev_k = 7'd9;
    10'd610: ev_k = 7'd9;
    10'd611: ev_k = 7'd9;
    10'd612: ev_k = 7'd9;
    10'd613: ev_k = 7'd9;
    10'd614: ev_k = 7'd9;
    10'd615: ev_k = 7'd9;
    10'd616: ev_k = 7'd9;
    10'd617: ev_k = 7'd9;
    10'd618: ev_k = 7'd9;
    10'd619: ev_k = 7'd9;
    10'd620: ev_k = 7'd9;
    10'd621: ev_k = 7'd9;
    10'd622: ev_k = 7'd9;
    10'd623: ev_k = 7'd9;
    10'd624: ev_k = 7'd9;
    10'd625: ev_k = 7'd9;
    10'd626: ev_k = 7'd9;
    10'd627: ev_k = 7'd9;
    10'd628: ev_k = 7'd9;
    10'd629: ev_k = 7'd9;
    10'd630: ev_k = 7'd9;
    10'd631: ev_k = 7'd9;
    10'd632: ev_k = 7'd9;
    10'd633: ev_k = 7'd9;
    10'd634: ev_k = 7'd9;
    10'd635: ev_k = 7'd9;
    10'd636: ev_k = 7'd9;
    10'd637: ev_k = 7'd9;
    10'd638: ev_k = 7'd9;
    10'd639: ev_k = 7'd9;
    10'd640: ev_k = 7'd0;
    10'd641: ev_k = 7'd1;
    10'd642: ev_k = 7'd2;
    10'd643: ev_k = 7'd3;
    10'd644: ev_k = 7'd20;
    10'd645: ev_k = 7'd21;
    10'd646: ev_k = 7'd22;
    10'd647: ev_k = 7'd23;
    10'd648: ev_k = 7'd24;
    10'd649: ev_k = 7'd25;
    10'd650: ev_k = 7'd26;
    10'd651: ev_k = 7'd40;
    10'd652: ev_k = 7'd41;
    10'd653: ev_k = 7'd42;
    10'd654: ev_k = 7'd43;
    10'd655: ev_k = 7'd27;
    10'd656: ev_k = 7'd28;
    10'd657: ev_k = 7'd4;
    10'd658: ev_k = 7'd5;
    10'd659: ev_k = 7'd6;
    10'd660: ev_k = 7'd8;
    10'd661: ev_k = 7'd44;
    10'd662: ev_k = 7'd29;
    10'd663: ev_k = 7'd9;
    10'd664: ev_k = 7'd9;
    10'd665: ev_k = 7'd9;
    10'd666: ev_k = 7'd9;
    10'd667: ev_k = 7'd9;
    10'd668: ev_k = 7'd9;
    10'd669: ev_k = 7'd9;
    10'd670: ev_k = 7'd9;
    10'd671: ev_k = 7'd9;
    10'd672: ev_k = 7'd9;
    10'd673: ev_k = 7'd9;
    10'd674: ev_k = 7'd9;
    10'd675: ev_k = 7'd9;
    10'd676: ev_k = 7'd9;
    10'd677: ev_k = 7'd9;
    10'd678: ev_k = 7'd9;
    10'd679: ev_k = 7'd9;
    10'd680: ev_k = 7'd9;
    10'd681: ev_k = 7'd9;
    10'd682: ev_k = 7'd9;
    10'd683: ev_k = 7'd9;
    10'd684: ev_k = 7'd9;
    10'd685: ev_k = 7'd9;
    10'd686: ev_k = 7'd9;
    10'd687: ev_k = 7'd9;
    10'd688: ev_k = 7'd9;
    10'd689: ev_k = 7'd9;
    10'd690: ev_k = 7'd9;
    10'd691: ev_k = 7'd9;
    10'd692: ev_k = 7'd9;
    10'd693: ev_k = 7'd9;
    10'd694: ev_k = 7'd9;
    10'd695: ev_k = 7'd9;
    10'd696: ev_k = 7'd9;
    10'd697: ev_k = 7'd9;
    10'd698: ev_k = 7'd9;
    10'd699: ev_k = 7'd9;
    10'd700: ev_k = 7'd9;
    10'd701: ev_k = 7'd9;
    10'd702: ev_k = 7'd9;
    10'd703: ev_k = 7'd9;
    10'd704: ev_k = 7'd9;
    10'd705: ev_k = 7'd9;
    10'd706: ev_k = 7'd9;
    10'd707: ev_k = 7'd9;
    10'd708: ev_k = 7'd9;
    10'd709: ev_k = 7'd9;
    10'd710: ev_k = 7'd9;
    10'd711: ev_k = 7'd9;
    10'd712: ev_k = 7'd9;
    10'd713: ev_k = 7'd9;
    10'd714: ev_k = 7'd9;
    10'd715: ev_k = 7'd9;
    10'd716: ev_k = 7'd9;
    10'd717: ev_k = 7'd9;
    10'd718: ev_k = 7'd9;
    10'd719: ev_k = 7'd9;
    10'd720: ev_k = 7'd9;
    10'd721: ev_k = 7'd9;
    10'd722: ev_k = 7'd9;
    10'd723: ev_k = 7'd9;
    10'd724: ev_k = 7'd9;
    10'd725: ev_k = 7'd9;
    10'd726: ev_k = 7'd9;
    10'd727: ev_k = 7'd9;
    10'd728: ev_k = 7'd9;
    10'd729: ev_k = 7'd9;
    10'd730: ev_k = 7'd9;
    10'd731: ev_k = 7'd9;
    10'd732: ev_k = 7'd9;
    10'd733: ev_k = 7'd9;
    10'd734: ev_k = 7'd9;
    10'd735: ev_k = 7'd9;
    10'd736: ev_k = 7'd9;
    10'd737: ev_k = 7'd9;
    10'd738: ev_k = 7'd9;
    10'd739: ev_k = 7'd9;
    10'd740: ev_k = 7'd9;
    10'd741: ev_k = 7'd9;
    10'd742: ev_k = 7'd9;
    10'd743: ev_k = 7'd9;
    10'd744: ev_k = 7'd9;
    10'd745: ev_k = 7'd9;
    10'd746: ev_k = 7'd9;
    10'd747: ev_k = 7'd9;
    10'd748: ev_k = 7'd9;
    10'd749: ev_k = 7'd9;
    10'd750: ev_k = 7'd9;
    10'd751: ev_k = 7'd9;
    10'd752: ev_k = 7'd9;
    10'd753: ev_k = 7'd9;
    10'd754: ev_k = 7'd9;
    10'd755: ev_k = 7'd9;
    10'd756: ev_k = 7'd9;
    10'd757: ev_k = 7'd9;
    10'd758: ev_k = 7'd9;
    10'd759: ev_k = 7'd9;
    10'd760: ev_k = 7'd9;
    10'd761: ev_k = 7'd9;
    10'd762: ev_k = 7'd9;
    10'd763: ev_k = 7'd9;
    10'd764: ev_k = 7'd9;
    10'd765: ev_k = 7'd9;
    10'd766: ev_k = 7'd9;
    10'd767: ev_k = 7'd9;
    10'd768: ev_k = 7'd0;
    10'd769: ev_k = 7'd1;
    10'd770: ev_k = 7'd2;
    10'd771: ev_k = 7'd3;
    10'd772: ev_k = 7'd20;
    10'd773: ev_k = 7'd21;
    10'd774: ev_k = 7'd22;
    10'd775: ev_k = 7'd23;
    10'd776: ev_k = 7'd24;
    10'd777: ev_k = 7'd25;
    10'd778: ev_k = 7'd26;
    10'd779: ev_k = 7'd27;
    10'd780: ev_k = 7'd28;
    10'd781: ev_k = 7'd4;
    10'd782: ev_k = 7'd5;
    10'd783: ev_k = 7'd6;
    10'd784: ev_k = 7'd7;
    10'd785: ev_k = 7'd8;
    10'd786: ev_k = 7'd29;
    10'd787: ev_k = 7'd9;
    10'd788: ev_k = 7'd9;
    10'd789: ev_k = 7'd9;
    10'd790: ev_k = 7'd9;
    10'd791: ev_k = 7'd9;
    10'd792: ev_k = 7'd9;
    10'd793: ev_k = 7'd9;
    10'd794: ev_k = 7'd9;
    10'd795: ev_k = 7'd9;
    10'd796: ev_k = 7'd9;
    10'd797: ev_k = 7'd9;
    10'd798: ev_k = 7'd9;
    10'd799: ev_k = 7'd9;
    10'd800: ev_k = 7'd9;
    10'd801: ev_k = 7'd9;
    10'd802: ev_k = 7'd9;
    10'd803: ev_k = 7'd9;
    10'd804: ev_k = 7'd9;
    10'd805: ev_k = 7'd9;
    10'd806: ev_k = 7'd9;
    10'd807: ev_k = 7'd9;
    10'd808: ev_k = 7'd9;
    10'd809: ev_k = 7'd9;
    10'd810: ev_k = 7'd9;
    10'd811: ev_k = 7'd9;
    10'd812: ev_k = 7'd9;
    10'd813: ev_k = 7'd9;
    10'd814: ev_k = 7'd9;
    10'd815: ev_k = 7'd9;
    10'd816: ev_k = 7'd9;
    10'd817: ev_k = 7'd9;
    10'd818: ev_k = 7'd9;
    10'd819: ev_k = 7'd9;
    10'd820: ev_k = 7'd9;
    10'd821: ev_k = 7'd9;
    10'd822: ev_k = 7'd9;
    10'd823: ev_k = 7'd9;
    10'd824: ev_k = 7'd9;
    10'd825: ev_k = 7'd9;
    10'd826: ev_k = 7'd9;
    10'd827: ev_k = 7'd9;
    10'd828: ev_k = 7'd9;
    10'd829: ev_k = 7'd9;
    10'd830: ev_k = 7'd9;
    10'd831: ev_k = 7'd9;
    10'd832: ev_k = 7'd9;
    10'd833: ev_k = 7'd9;
    10'd834: ev_k = 7'd9;
    10'd835: ev_k = 7'd9;
    10'd836: ev_k = 7'd9;
    10'd837: ev_k = 7'd9;
    10'd838: ev_k = 7'd9;
    10'd839: ev_k = 7'd9;
    10'd840: ev_k = 7'd9;
    10'd841: ev_k = 7'd9;
    10'd842: ev_k = 7'd9;
    10'd843: ev_k = 7'd9;
    10'd844: ev_k = 7'd9;
    10'd845: ev_k = 7'd9;
    10'd846: ev_k = 7'd9;
    10'd847: ev_k = 7'd9;
    10'd848: ev_k = 7'd9;
    10'd849: ev_k = 7'd9;
    10'd850: ev_k = 7'd9;
    10'd851: ev_k = 7'd9;
    10'd852: ev_k = 7'd9;
    10'd853: ev_k = 7'd9;
    10'd854: ev_k = 7'd9;
    10'd855: ev_k = 7'd9;
    10'd856: ev_k = 7'd9;
    10'd857: ev_k = 7'd9;
    10'd858: ev_k = 7'd9;
    10'd859: ev_k = 7'd9;
    10'd860: ev_k = 7'd9;
    10'd861: ev_k = 7'd9;
    10'd862: ev_k = 7'd9;
    10'd863: ev_k = 7'd9;
    10'd864: ev_k = 7'd9;
    10'd865: ev_k = 7'd9;
    10'd866: ev_k = 7'd9;
    10'd867: ev_k = 7'd9;
    10'd868: ev_k = 7'd9;
    10'd869: ev_k = 7'd9;
    10'd870: ev_k = 7'd9;
    10'd871: ev_k = 7'd9;
    10'd872: ev_k = 7'd9;
    10'd873: ev_k = 7'd9;
    10'd874: ev_k = 7'd9;
    10'd875: ev_k = 7'd9;
    10'd876: ev_k = 7'd9;
    10'd877: ev_k = 7'd9;
    10'd878: ev_k = 7'd9;
    10'd879: ev_k = 7'd9;
    10'd880: ev_k = 7'd9;
    10'd881: ev_k = 7'd9;
    10'd882: ev_k = 7'd9;
    10'd883: ev_k = 7'd9;
    10'd884: ev_k = 7'd9;
    10'd885: ev_k = 7'd9;
    10'd886: ev_k = 7'd9;
    10'd887: ev_k = 7'd9;
    10'd888: ev_k = 7'd9;
    10'd889: ev_k = 7'd9;
    10'd890: ev_k = 7'd9;
    10'd891: ev_k = 7'd9;
    10'd892: ev_k = 7'd9;
    10'd893: ev_k = 7'd9;
    10'd894: ev_k = 7'd9;
    10'd895: ev_k = 7'd9;
    10'd896: ev_k = 7'd0;
    10'd897: ev_k = 7'd1;
    10'd898: ev_k = 7'd2;
    10'd899: ev_k = 7'd3;
    10'd900: ev_k = 7'd20;
    10'd901: ev_k = 7'd21;
    10'd902: ev_k = 7'd22;
    10'd903: ev_k = 7'd23;
    10'd904: ev_k = 7'd24;
    10'd905: ev_k = 7'd25;
    10'd906: ev_k = 7'd26;
    10'd907: ev_k = 7'd40;
    10'd908: ev_k = 7'd41;
    10'd909: ev_k = 7'd42;
    10'd910: ev_k = 7'd43;
    10'd911: ev_k = 7'd27;
    10'd912: ev_k = 7'd28;
    10'd913: ev_k = 7'd4;
    10'd914: ev_k = 7'd5;
    10'd915: ev_k = 7'd6;
    10'd916: ev_k = 7'd7;
    10'd917: ev_k = 7'd8;
    10'd918: ev_k = 7'd44;
    10'd919: ev_k = 7'd29;
    10'd920: ev_k = 7'd9;
    10'd921: ev_k = 7'd9;
    10'd922: ev_k = 7'd9;
    10'd923: ev_k = 7'd9;
    10'd924: ev_k = 7'd9;
    10'd925: ev_k = 7'd9;
    10'd926: ev_k = 7'd9;
    10'd927: ev_k = 7'd9;
    10'd928: ev_k = 7'd9;
    10'd929: ev_k = 7'd9;
    10'd930: ev_k = 7'd9;
    10'd931: ev_k = 7'd9;
    10'd932: ev_k = 7'd9;
    10'd933: ev_k = 7'd9;
    10'd934: ev_k = 7'd9;
    10'd935: ev_k = 7'd9;
    10'd936: ev_k = 7'd9;
    10'd937: ev_k = 7'd9;
    10'd938: ev_k = 7'd9;
    10'd939: ev_k = 7'd9;
    10'd940: ev_k = 7'd9;
    10'd941: ev_k = 7'd9;
    10'd942: ev_k = 7'd9;
    10'd943: ev_k = 7'd9;
    10'd944: ev_k = 7'd9;
    10'd945: ev_k = 7'd9;
    10'd946: ev_k = 7'd9;
    10'd947: ev_k = 7'd9;
    10'd948: ev_k = 7'd9;
    10'd949: ev_k = 7'd9;
    10'd950: ev_k = 7'd9;
    10'd951: ev_k = 7'd9;
    10'd952: ev_k = 7'd9;
    10'd953: ev_k = 7'd9;
    10'd954: ev_k = 7'd9;
    10'd955: ev_k = 7'd9;
    10'd956: ev_k = 7'd9;
    10'd957: ev_k = 7'd9;
    10'd958: ev_k = 7'd9;
    10'd959: ev_k = 7'd9;
    10'd960: ev_k = 7'd9;
    10'd961: ev_k = 7'd9;
    10'd962: ev_k = 7'd9;
    10'd963: ev_k = 7'd9;
    10'd964: ev_k = 7'd9;
    10'd965: ev_k = 7'd9;
    10'd966: ev_k = 7'd9;
    10'd967: ev_k = 7'd9;
    10'd968: ev_k = 7'd9;
    10'd969: ev_k = 7'd9;
    10'd970: ev_k = 7'd9;
    10'd971: ev_k = 7'd9;
    10'd972: ev_k = 7'd9;
    10'd973: ev_k = 7'd9;
    10'd974: ev_k = 7'd9;
    10'd975: ev_k = 7'd9;
    10'd976: ev_k = 7'd9;
    10'd977: ev_k = 7'd9;
    10'd978: ev_k = 7'd9;
    10'd979: ev_k = 7'd9;
    10'd980: ev_k = 7'd9;
    10'd981: ev_k = 7'd9;
    10'd982: ev_k = 7'd9;
    10'd983: ev_k = 7'd9;
    10'd984: ev_k = 7'd9;
    10'd985: ev_k = 7'd9;
    10'd986: ev_k = 7'd9;
    10'd987: ev_k = 7'd9;
    10'd988: ev_k = 7'd9;
    10'd989: ev_k = 7'd9;
    10'd990: ev_k = 7'd9;
    10'd991: ev_k = 7'd9;
    10'd992: ev_k = 7'd9;
    10'd993: ev_k = 7'd9;
    10'd994: ev_k = 7'd9;
    10'd995: ev_k = 7'd9;
    10'd996: ev_k = 7'd9;
    10'd997: ev_k = 7'd9;
    10'd998: ev_k = 7'd9;
    10'd999: ev_k = 7'd9;
    10'd1000: ev_k = 7'd9;
    10'd1001: ev_k = 7'd9;
    10'd1002: ev_k = 7'd9;
    10'd1003: ev_k = 7'd9;
    10'd1004: ev_k = 7'd9;
    10'd1005: ev_k = 7'd9;
    10'd1006: ev_k = 7'd9;
    10'd1007: ev_k = 7'd9;
    10'd1008: ev_k = 7'd9;
    10'd1009: ev_k = 7'd9;
    10'd1010: ev_k = 7'd9;
    10'd1011: ev_k = 7'd9;
    10'd1012: ev_k = 7'd9;
    10'd1013: ev_k = 7'd9;
    10'd1014: ev_k = 7'd9;
    10'd1015: ev_k = 7'd9;
    10'd1016: ev_k = 7'd9;
    10'd1017: ev_k = 7'd9;
    10'd1018: ev_k = 7'd9;
    10'd1019: ev_k = 7'd9;
    10'd1020: ev_k = 7'd9;
    10'd1021: ev_k = 7'd9;
    10'd1022: ev_k = 7'd9;
    10'd1023: ev_k = 7'd9;
    default: ev_k = 7'd0;
    endcase
end
// synthesis translate_off
always @(posedge clk) if(rst_n && ev_k != ev_canon(ev_inner, ev_haserr, ev_vm, d_k)) begin
    $display("[core2] EV_K TABLE MISMATCH"); $finish;
end
// synthesis translate_on

//==============================================================================
// pipeline registers (one micro-op each): A, X, W
//==============================================================================
`define C2_UOP(p) \
    reg p``_v, p``_last, p``_wr, p``_fw, p``_immb, p``_ra_v, p``_rb_v, p``_ea_b, p``_ea_i, p``_ad32, p``_wr2, p``_xlat, p``_bto; \
    reg [3:0] p``_rd2; reg [1:0] p``_sz2, p``_cnt; reg p``_ev, p``_first, p``_ret, p``_cplov, p``_sys, p``_ind, p``_ipf, p``_ipw; \
    reg [5:0] p``_cls; reg [4:0] p``_fn; reg [1:0] p``_sz, p``_msz, p``_ea_sc, p``_am; reg [2:0] p``_mem, p``_seg; \
    reg [3:0] p``_ra, p``_rb, p``_rd; reg [2:0] p``_ea_base, p``_ea_idx; reg [31:0] p``_imm, p``_disp, p``_tgt, p``_eip, p``_nxt;
`C2_UOP(a)
`C2_UOP(x)
`C2_UOP(w)
reg  [31:0] a_lin;                      // A: the linear address (computed in A's first cycle)
reg         a_lin_ok, a_ld_ok;
reg  [31:0] a_ld, a_ld_hi;              // A: the loaded value (descriptors: 8 bytes)
reg  [31:0] x_ar, x_br, x_c, x_lin;
wire [31:0] x_a, x_b;                   // X's operands: the registered ones, or forwarded from W's result (x_fa / x_fb)
reg         x_fa, x_fb, x_fah, x_fbh;   // forward A / B from w_res; h: the high byte (AH..BH) of a 32-bit result
reg  [1:0]  x_fas, x_fbs;               // the size the operand is read at       // X: operands, the address
reg  [4:0]  x_shc;                      // X: the shift count
reg         x_pf, x_pf_ac;              // X: the micro-op's read faulted
reg  [15:0] x_pf_err;
reg  [31:0] x_pf_cr2;
reg  [31:0] w_res2;                     // W: the second register write
reg         w_fault, w_ftrap;           // W: raise an event (exception / INT n) instead of committing
reg         w_ldw;                      // (C13) W holds a plain load whose data is still on its way
reg         w_tsgo;                     // W: (with w_fault) not a fault - start a task switch (C_TSS start)
reg  [7:0]  w_fvec;
reg  [15:0] w_ferr;                     // W: the error code of the exception
reg  [31:0] w_fcr2;                     // W: CR2 of a read page fault
reg  [31:0] esp_ckpt;                   // ESP before the current instruction (a fault in a later micro-op restores it)
reg  [31:0] efl_ckpt;                   // EFLAGS likewise (CMPXCHG's compare commits before its store)
reg  [63:0] w_desc;                     // W: a descriptor to write into a segment register
reg         w_efl;                      // W: writes EFLAGS from w_res (POPF / SAHF image, mask in w_fn)
reg  [31:0] w_res, w_sd, w_lin;         // W: register value, store data, address
reg  [5:0]  w_flags, w_fmask;
reg         w_taken;
reg  [31:0] w_b;

function [31:0] msk(input [31:0] v, input [1:0] s); msk = s == SZ8 ? { 24'd0, v[7:0] } : s == SZ16 ? { 16'd0, v[15:0] } : v; endfunction
function [31:0] nbytes(input [1:0] s); nbytes = s == SZ8 ? 32'd1 : s == SZ16 ? 32'd2 : 32'd4; endfunction
// register read (byte registers: 4-7 = AH CH DH BH when 8-bit)
function [31:0] rdreg(input [3:0] n, input [1:0] s);
    begin
        if(n[3]) rdreg = msk(t[n[2:0]], s);
        else if(s == SZ8) rdreg = n[2] ? { 24'd0, r[n[1:0]][15:8] } : { 24'd0, r[n[2:0]][7:0] };
        else if(s == SZ16) rdreg = { 16'd0, r[n[2:0]][15:0] };
        else rdreg = r[n[2:0]];
    end
endfunction
// (area, 5 Dec 2026) A's two register operands each read the register file once (ra_raw / rb_raw, plus the AH..BH
// byte); the sites size the value (rdsz) - was one read multiplexer per rdreg call (a_rb: 5 calls, a_ra: 2)
function [31:0] rdsz(input [31:0] raw, input [7:0] h8, input [3:0] n, input [1:0] s);
    begin
        if(n[3]) rdsz = msk(raw, s);
        else if(s == SZ8) rdsz = n[2] ? { 24'd0, h8 } : { 24'd0, raw[7:0] };
        else if(s == SZ16) rdsz = { 16'd0, raw[15:0] };
        else rdsz = raw;
    end
endfunction
// forwarding: a result of these classes is final when it leaves X (w_res, port 1)
function fwcls(input [5:0] c); fwcls = c == C_ALU || c == C_MOV || c == C_LEA || c == C_EXT || c == C_XT || c == C_SETCC || c == C_ADDNF ||
                                       c == C_REPEND || c == C_SADV; endfunction
// the consumer's read can be taken from the producer's result: a full 32-bit write, or the same register at the same size
function fok(input [3:0] prd, input [1:0] psz, input [3:0] crd, input [1:0] csz); fok = psz == SZ32 || (psz == csz && prd == crd); endfunction
function [31:0] fwv(input [31:0] v, input h, input [1:0] csz); fwv = h ? { 24'd0, v[15:8] } : msk(v, csz); endfunction
// (C7c) a load that left A with its read in flight: the data is in x_ldd (a register right after the cache, timing:
// C3r2 had read data -> x_ar's whole input mux, -0.48 ns); x_lda / x_ldb select it in place of x_ar / x_br
assign x_a = x_fa ? fwv(w_res, x_fah, x_fas) : x_lda ? x_ldd : x_ar;
assign x_b = x_fb ? fwv(w_res, x_fbh, x_fbs) : x_ldb ? x_ldd : x_br;
function [3:0] phys(input [3:0] n, input [1:0] s); phys = (~n[3] && s == SZ8) ? { 2'b00, n[1:0] } : n; endfunction
function hit(input v, input [3:0] p, input xv, input xw, input [3:0] xp, input wv, input ww, input [3:0] wp);
    hit = v && ((xv && xw && xp == p) || (wv && ww && wp == p));
endfunction

// hazards in A
wire [3:0] x_pd = phys(x_rd, x_sz), w_pd = phys(w_rd, w_sz);
// a port-2 write in flight to register p (ESP of POP / RET, a string pointer, ...)
// (byte writes: registers 4-7 are AH..BH - mapped like port 1's)
wire [3:0] x_p2 = phys(x_rd2, x_sz2), w_p2 = phys(w_rd2, w_sz2);
function rd2h(input [3:0] p); rd2h = (x_v && x_wr2 && x_p2 == p) || (w_v && w_wr2 && w_p2 == p); endfunction
// AGU forwarding (C6): the base register written by the micro-op in W with a final value - port 1 of a simple
// class (or PUSH / CALL's ESP), port 2 of POP or a string memory micro-op (the pointer step) - comes from W
wire [3:0]  a_bp   = { 1'b0, a_ea_base };
wire        a_wf1  = w_v && w_wr && w_rd == a_bp && w_sz == SZ32 && ~w_ldw &&
                     (fwcls(w_cls) || w_cls == C_PUSH || w_cls == C_CALL);
wire        a_wf2  = w_v && w_wr2 && w_rd2 == a_bp && w_sz2 == SZ32 && (w_cls == C_POP || w_cls == C_MOV) &&
                     ~(w_wr && w_pd == a_bp);                                 // (port 1 wins on the same register)
wire        a_bfwd = a_wf1 || a_wf2;
wire [31:0] a_basev = a_wf1 ? w_res : a_wf2 ? w_res2 : r[a_ea_base];
wire a_ea_haz = (a_ea_b && ((x_v && ((x_wr && x_pd == a_bp) || (x_wr2 && x_p2 == a_bp))) ||
                            (w_v && ((w_wr && w_pd == a_bp) || (w_wr2 && w_p2 == a_bp)) && ~a_bfwd))) ||
                (a_ea_i && a_am != AM_LIN && (hit(1'b1, { 1'b0, a_ea_idx }, x_v, x_wr, x_pd, w_v, w_wr, w_pd) || rd2h({ 1'b0, a_ea_idx }))) ||
                (a_ea_i && a_am == AM_LIN && (hit(1'b1, R_T6, x_v, x_wr, x_pd, w_v, w_wr, w_pd) || rd2h(R_T6))) ||   // (AM_LIN + T6: I/O bitmap, call-gate copy)
                (x_v && (x_cls == C_MOVS || x_cls == C_SEGW)) || (w_v && (w_cls == C_MOVS || w_cls == C_SEGW)) ||   // (a segment base changes)
                (a_xlat && (hit(1'b1, 4'd0, x_v, x_wr, x_pd, w_v, w_wr, w_pd) || rd2h(4'd0))) ||
                (a_am == AM_DESC && (hit(1'b1, phys(a_rb, SZ16), x_v, x_wr, x_pd, w_v, w_wr, w_pd) || rd2h(phys(a_rb, SZ16)))) ||
                (a_bto && (hit(1'b1, { 1'b0, a_rb[2:0] }, x_v, x_wr, x_pd, w_v, w_wr, w_pd) || rd2h({ 1'b0, a_rb[2:0] })));
// operand forwarding (C6): a register operand of a simple consumer, written by a simple producer in X (forwarded from
// w_res while the consumer is in X) or in W (taken from w_res as it moves into X), does not wait for the write
wire [1:0] a_rbs  = (a_cls == C_OUT || a_cls == C_IN || a_cls == C_IOCHK) ? SZ16 : (a_cls == C_XT || a_cls == C_PUSH || a_cls == C_CALL) ? a_msz : a_sz;
wire [3:0] a_pa   = a_cls == C_EXT ? 4'd0 : phys(a_ra, a_sz), a_pb = phys(a_rb, a_rbs);
wire x_fwp = x_v && x_wr && fwcls(x_cls), w_fwp = w_v && w_wr && fwcls(w_cls) && ~w_ldw;
wire a_fa_c = (a_cls == C_ALU || a_cls == C_MOV || a_cls == C_ADDNF || a_cls == C_REPEND || a_cls == C_SADV) && a_mem != M_LDA && a_mem != M_RMW;
wire a_fb_c = ~a_immb && a_mem != M_LD && ((a_cls == C_ALU && ~(a_fn >= A_BT && a_fn <= 5'd28)) || a_cls == C_MOV || a_cls == C_ADDNF ||
                                           a_cls == C_XT || (a_cls == C_PUSH && a_fn[1:0] == 2'b00));
wire xh_a = x_v && x_wr && x_pd == a_pa, wh_a = w_v && w_wr && w_pd == a_pa;
wire xh_b = x_v && x_wr && x_pd == a_pb, wh_b = w_v && w_wr && w_pd == a_pb;
wire fx_a = a_fa_c && x_fwp && fok(x_rd, x_sz, a_ra, a_sz),  fw_a = a_fa_c && w_fwp && fok(w_rd, w_sz, a_ra, a_sz);
wire fx_b = a_fb_c && x_fwp && fok(x_rd, x_sz, a_rb, a_rbs), fw_b = a_fb_c && w_fwp && fok(w_rd, w_sz, a_rb, a_rbs);
wire hb_a = ~a_ra[3] && a_sz == SZ8 && a_ra[2], hb_b = ~a_rb[3] && a_rbs == SZ8 && a_rb[2];     // AH..BH read
wire [31:0] ra_raw = a_ra[3] ? t[a_ra[2:0]] : r[a_ra[2:0]], rb_raw = a_rb[3] ? t[a_rb[2:0]] : r[a_rb[2:0]];   // (see rdsz)
wire [7:0]  ra_h8  = r[a_ra[1:0]][15:8], rb_h8 = r[a_rb[1:0]][15:8];
// (C6) PUSH / POP / CALL: ESP comes from the stack address's base (forwarded from W like it), not from port A
wire a_espb = (a_cls == C_PUSH || a_cls == C_POP || a_cls == C_CALL) && a_am == AM_STK && a_ra_v && a_ra == 4'd4 &&
              a_ea_b && a_ea_base == 3'd4;
wire ra_haz = a_ra_v && ~a_espb && (xh_a ? ~fx_a : (wh_a && ~fw_a));
wire rb_haz = a_rb_v && (xh_b ? ~fx_b : (wh_b && ~fw_b));
wire a_src_haz = ra_haz || rb_haz ||
                 (a_cls == C_LEA && a_ea_haz) ||
                 (a_cls == C_RDS && ((x_v && (x_cls == C_MOVS || x_cls == C_SEGW)) || (w_v && (w_cls == C_MOVS || w_cls == C_SEGW)))) ||
                 // implicit reads: CL (shift count), EDX (MUL / DIV's third operand), EAX (CMPXCHG), T1 (BOUND)
                 hit(a_cnt == 2'd3, 4'd1, x_v, x_wr, x_pd, w_v, w_wr, w_pd) ||
                 hit(a_cls == C_MD, 4'd2, x_v, x_wr, x_pd, w_v, w_wr, w_pd) ||
                 hit(a_cls == C_CMPX, 4'd0, x_v, x_wr, x_pd, w_v, w_wr, w_pd) ||
                 hit(a_cls == C_BOUND, R_T1, x_v, x_wr, x_pd, w_v, w_wr, w_pd) ||
                 hit(a_cls == C_SEGW && a_fn[3], R_T0, x_v, x_wr, x_pd, w_v, w_wr, w_pd) ||
                 // port-2 writes in flight to a register this micro-op reads
                 (a_ra_v && ~a_espb && rd2h(a_pa)) || (a_rb_v && rd2h(a_pb)) || (a_cnt == 2'd3 && rd2h(4'd1)) || (a_cls == C_MD && rd2h(4'd2)) ||
                 (a_cls == C_CMPX && rd2h(4'd0)) || (a_cls == C_BOUND && rd2h(R_T1)) || (a_cls == C_SEGW && a_fn[3] && rd2h(R_T0)) ||
                 // (a port-2 write to a T register - descriptor loads' T3: the system micro-ops read T0-T3 directly - wait)
                 (x_v && x_wr2 && x_rd2[3]) || (w_v && w_wr2 && w_rd2[3]);
wire a_needs_lin = (a_mem != M_NONE && ~a_dskip) || a_cls == C_INVLPG || (a_cls == C_ESC && a_fn == 5'd0 && a_imm[7:6] != 2'b11);
wire a_needs_ld  = (a_mem == M_LD || a_mem == M_LDA || a_mem == M_RMW) && ~a_dskip;
wire st_pending  = (x_v && (x_mem == M_ST || x_mem == M_RMW)) || (w_v && (w_mem == M_ST || w_mem == M_RMW));
// (C6) an ordinary data load is requested in the cycle its address is computed (a_lin_c; the memory unit
// registers it before the TLB lookup), not a cycle later from a_lin: one cycle less per load
`ifdef C6_NO_EARLYLD
wire a_early     = 1'b0;                       // (bisect build: loads a cycle later again)
`else
wire a_early     = a_v && ~a_lin_ok && ~a_ea_haz && (a_am == AM_EA || a_am == AM_STK);
`endif
// (C6) a load may go ahead of an older store that is in W: W's write request is up from its first cycle, and the
// memory unit takes requests through one TLB, one at a time, a write before a read - so the store reaches the dcache
// (and any page walk) first, whatever the addresses (aliases included). Not a store in X (its request is not up yet),
// and not a store in W that crosses a 16-byte line (split in two writes: a read could pass between them).
wire w_store   = w_v && (w_mem == M_ST || w_mem == M_RMW) && ~w_fault;
wire w_smc_hit = w_store && ~w_ev && (w_lin - (dbase(sd[CS]) + w_nxt) < 32'd64);
wire w_drhit   = w_store && ((dr_n != 2'd0 && w_lin - dr_lin0 < 32'd128) || (dr_n == 2'd2 && w_lin - dr_lin1 < 32'd128));   // a store into a redirected target's code
wire st_x       = x_v && (x_mem == M_ST || x_mem == M_RMW);
wire st_wx      = w_v && (w_mem == M_ST || w_mem == M_RMW) && w_lin[3:0] > 4'd12;
wire st_w       = w_v && (w_mem == M_ST || w_mem == M_RMW);
`ifdef C6_NO_LDBYP
wire ld_st_wait = st_pending;
`else
wire ld_st_wait = st_x || st_wx || (st_w && (w_smc_hit || w_drhit));   // (a store into fetched code: W then waits for
                                                                    // reads in flight - and would miss its write_done)
`endif
// (C7) A's own read is in flight (issued for the micro-op now in A): a read_done is A's only then - the memory unit can
// show done for a second cycle on its slow paths, which the next micro-op (now in A a cycle earlier) took as its own
reg  a_rdiss;
// (C7b) X holds a load whose data is still on its way (its read was issued in A)
reg         x_ldw;
reg         x_lda, x_ldb;           // (C7c) x_a / x_b = x_ldd
reg  [31:0] x_ldd;
// (C7) store-to-load forwarding: a plain load of the same linear address and size as the store in W takes W's store
// data instead of reading memory (push then pop, spill then reload); otherwise it waited for the write to go first.
// Only with the address registered (a_lin) and no read of its own in flight. `C7_NO_STFWD` builds without it.
// Not in the VGA window (linear A0000-BFFFF, #51): a planar read must reach the VGA - it loads the latches and reads
// the plane the read map selects, not what was written (Windows' VGA.DRV, safe mode: the cursor's save-under).
wire w_vga = w_lin[31:17] == 15'h0005;
`ifdef C7_NO_STFWD
wire a_fwd = 1'b0;
`else
wire a_fwd = a_v && ~w_vga && a_lin_ok && ~a_ld_ok && ~a_pf && ~a_rdiss && ~a_dskip && (a_mem == M_LD || a_mem == M_LDA) &&
             a_cls != C_DLD && a_cls != C_GLD && w_v && w_mem == M_ST && ~w_fault && ~w_spf && ~w_esc &&
             w_lin == a_lin && w_msz == a_msz && a_msz != 2'd3 &&
             ~(x_v && (x_mem == M_ST || x_mem == M_RMW));   // (not past a younger store in X - it may write the same
                                                             //  bytes: push gs / pop r32, found with the stack engine - since removed - 5 Dec 2026)
`endif
// a possible forward (the low 12 address bits match the store in W): the early read waits a cycle for the full compare
`ifdef C7_NO_STFWD
wire a_fwd_maybe = 1'b0;
`else
wire a_fwd_maybe = a_early && (a_mem == M_LD || a_mem == M_LDA) && w_v && w_mem == M_ST && ~w_esc && ~w_vga && a_lin_c[11:0] == w_lin[11:0];
`endif
// (#56 phase 4) an x87 operand load waits while an older x87 instruction that reads or writes memory itself (in W,
// esc_rd / esc_wr: the read port, and a store the load must see) is in X or W
wire a_escw      = a_cls == C_ESC && ((x_v && x_cls == C_ESC && x_mem != M_LD && x_imm[7:6] != 2'b11) ||
                                      (w_v && w_cls == C_ESC && w_mem != M_LD && w_imm[7:6] != 2'b11));

// W: x87 ESC / FWAIT (W runs it: checks, start, the memory pieces, the end)
reg  [1:0]  esc_st;                     // 0 checks / start, 1 next piece, 3 end
reg  [4:0]  esc_k;
reg  [31:0] esc_off;
reg         fpu_start, fpu_abort, fpu_dinv, fpu_ack;
reg  [31:0] fpu_din;
wire [4:0]  fd_n;
wire [26:0] fd_wm;
wire        fd_load, fd_store, fd_ctrl, fd_ax;
wire [10:0] fpu_opc = w_imm[10:0];
fpu_decode fpu_dec (.opcode(fpu_opc), .op16(w_sz == SZ16), .n(fd_n), .word_mask(fd_wm), .load(fd_load),
                    .store(fd_store), .ctrl(fd_ctrl), .ax(fd_ax));
wire        fpu_busy, fpu_brun, fpu_idle, fpu_out_valid, fpu_out_word, fpu_out_skip, fpu_ax_we, fpu_ferr, fpu_unimpl;
wire [31:0] fpu_dout;
wire [15:0] fpu_ax, fpu_status;
wire        fpu_pm = cr0_pe && ~f_vm;
`ifdef NO_FPU
assign fpu_busy = 1'b0; assign fpu_brun = 1'b0; assign fpu_idle = 1'b1; assign fpu_out_valid = 1'b0; assign fpu_out_word = 1'b0; assign fpu_out_skip = 1'b1;
assign fpu_ax_we = 1'b0; assign fpu_ferr = 1'b0; assign fpu_unimpl = 1'b0;
assign fpu_dout = 32'd0; assign fpu_ax = 16'hFFFF; assign fpu_status = 16'hFFFF;
`else
fpu fpu_inst (
    .clk(clk), .rst_n(rst_n), .start(fpu_start), .abort(fpu_abort), .opcode(fpu_opc), .op16(w_sz == SZ16), .pm(fpu_pm),
    .ip(fpu_pm ? w_eip : w_eip + dbase(sd[CS])), .cs(sel[CS]), .dp(w_tgt), .ds(16'd0),
    .din(fpu_din), .din_valid(fpu_dinv), .dout(fpu_dout), .out_valid(fpu_out_valid), .out_word(fpu_out_word),
    .out_skip(fpu_out_skip), .dout_ack(fpu_ack), .busy(fpu_busy), .busy_run(fpu_brun), .idle(fpu_idle), .ax_we(fpu_ax_we), .ax(fpu_ax),
    .ferr(fpu_ferr), .status(fpu_status), .unimpl(fpu_unimpl));
`endif
wire w_esc     = w_v && w_cls == C_ESC;
// a store piece is latched (and acknowledged to the FPU) when it starts, then written; loads: one idle
// cycle between pieces
reg         esc_wbusy, esc_gap;
reg  [31:0] esc_wdata;
reg  [2:0]  esc_wlen;
wire esc_rd    = w_esc && w_fn == 5'd0 && esc_st == 2'd1 && fd_load && ~esc_gap;
wire esc_wgo   = w_esc && w_fn == 5'd0 && esc_st == 2'd1 && ~fd_load && ~fpu_start && ~fpu_out_skip && fpu_out_valid && ~esc_wbusy && ~fpu_ack && ~sb_v;
wire esc_wr    = esc_wbusy;
// a piece faulted (#PF, or #AC): abort the instruction - the FPU restores its state at the start (a store's
// pop included) - and raise the fault at it; it runs again after the handler. (Windows maps fresh pages on
// first touch: without this an FSTP into a new page waited for its write forever, interrupts shut out.)
wire esc_rpf   = esc_rd && (read_page_fault || read_ac_fault);
wire esc_wpf   = esc_wr && (write_page_fault || write_ac_fault);
reg  [31:0] esc_lin;                    // w_lin + esc_off, kept as a register (no adder in front of the TLB lookup)
// the end: FWAIT when the FPU is idle; ESC after its pieces (stores / FNSTSW AX: when the result is out)
wire esc_done  = w_esc && (w_fn == 5'd1 ? fpu_idle && ~(fpu_ferr && cr0_ne)              // (FWAIT: a pending result too)
                                        : esc_st == 2'd3 && ~((fd_store || fd_ax) && (fpu_brun || fpu_start)));
// faults: #NM (EM / TS), #MF (a pending unmasked error, CR0.NE = 1; not for control instructions)
// (WAIT / FWAIT, w_fn 1: #NM iff MP and TS, as on a 486 - CPU_DIFFERENCES P4; EM does not matter for WAIT)
wire esc_nm    = w_esc && esc_st == 2'd0 && (w_fn == 5'd0 ? (cr0_em || cr0_ts) : (w_fn == 5'd1 && cr0_mp && cr0_ts));
wire esc_mf    = w_esc && esc_st == 2'd0 && fpu_ferr && cr0_ne && (w_fn == 5'd1 || (~fpu_brun && ~fd_ctrl)) && ~esc_nm;
// W's store finished (write_done is a one-cycle pulse): kept while W still waits for something else - a redirect
// waiting for a read in flight (C6: a load may go ahead of a store in W) must not miss it and wait forever
reg  w_wdone;
// INVLPG asks for its flush once: done, W may still wait (its refetch waits for a read in flight) - asking again
// would keep the TLB flushing and never serve that read (a deadlock with an early POP read)
reg  w_invd;
// INVLPG's TLB request, registered (timing, C3p1: W's class decode was in the path to the prefetch FIFO's write enable)
reg  invl_rq;
wire invl_done = invl_rq && tlbflushsingle_done;
reg  mem_wr_reset;                                          // clear the memory unit's sticky write fault flags
function contrib(input [7:0] v); contrib = v == 8'd0 || v == 8'd10 || v == 8'd11 || v == 8'd12 || v == 8'd13; endfunction
function haserr(input [7:0] v); haserr = v == 8'd8 || (v >= 8'd10 && v <= 8'd14) || v == 8'd17; endfunction
wire w_spf     = w_store && ~sb_v && (write_page_fault || write_ac_fault);     // the store page-faulted: an event instead
wire [7:0] f_vec = w_spf ? (write_page_fault ? 8'd14 : 8'd17) : w_fvec;
wire w_tflush  = w_taken && ~(w_pred && w_pmatch && ~(w_jr && dr_bad0) && ~w_drhit && ~w_smc_hit);   // a taken jump that must refetch
wire w_mis     = w_v && w_pred && ~w_taken;                         // predicted taken, not taken: refetch the next one
// a store into fetched code: refetch after the instruction (inside a multi-micro-op one, e.g. REP MOVS relocating
// code right after itself, the rest of its micro-ops run first; smc_pend carries it to the last one)
reg  smc_pend;
wire w_tfon;                            // this micro-op's EFLAGS write turns TF on (single-step: below)
reg  x_lovl, w_lovl;
wire w_lovr    = w_v && w_ready && w_lovl && w_last && ~w_taken;      // a refetch for a load that went ahead (LDSPEC)
wire w_smcr    = ~w_taken && w_last && (w_smc_hit || smc_pend || w_tfon || w_lovl);
// (C12, #54) Store buffer, one entry - build option `C12_SB` (off: sb_v stays 0 and the logic folds away; on, the
// first board build missed timing by 0.74 ns on the decode / W -> TLB paths, 2 Dec 2026). A plain store (one micro-op, no register or flag write: MOV / SETcc to memory;
// not line-crossing, not into fetched code, not system / x87 / an event's, not with TF) commits in the cycle W asks
// for its write, and the buffer keeps the request up until write_done (normally the next cycle: the TLB posts it).
// Faults stay precise: nothing younger commits (W waits, no I/O, no FPU start, no interrupt: pipe_empty) while the
// buffered store is unconfirmed (sb_wait); on its page / alignment fault (it has written nothing) everything younger
// is flushed (sb_flt is part of w_redir) and the store runs again from its EIP, unbuffered (sb_nobuf), faulting in W.
// Memory order is unchanged: its request stays up from W's first cycle, and the memory unit takes a write first.
reg         sb_v, sb_nobuf;
reg  [31:0] sb_lin, sb_sd, sb_eip;
reg  [2:0]  sb_len;
wire sb_done = sb_v && write_done;
wire sb_flt  = sb_v && (write_page_fault || write_ac_fault);
wire sb_wait = sb_v && ~write_done;
`ifdef C12_SB
wire w_sbok  = w_v && w_mem == M_ST && ~w_wr && ~w_wr2 && ~w_fw && w_first && w_last && ~w_ev && ~w_sys && ~w_esc &&
               ~w_fault && ~w_taken && w_lin[3:0] <= 4'd12 && ~w_lovl && ~w_smc_hit && ~w_drhit && ~smc_pend && ~f_tf && ~sb_nobuf;
`else
wire w_sbok  = 1'b0;    // (off: a store must not commit early - w_ready's early-commit term needs the buffer to take it)
`endif
wire w_ready   = ~w_v || ((~w_store || (w_sbok && ~sb_v) || (write_done && ~sb_v) || w_wdone || w_spf) && ~sb_wait && ~w_ldw &&
                          (w_cls != C_INVLPG || invl_done || w_invd) &&
                          (~w_esc || esc_done || esc_nm || esc_mf));   // W commits this cycle
reg  flush;                                                 // W redirected last cycle: drop D/A/X
// (C9) an indirect JMP / CALL that W redirects (not predicted, or to another target): train the BTB with its target
wire w_itr     = BTB_ON && w_v && w_ready && w_ind && w_taken && ~(w_pred && w_pmatch) && ~w_fault && ~w_spf;
wire w_redir   = (w_v && w_ready && (w_tflush || w_smcr || w_mis || w_fault || w_spf || esc_nm || esc_mf)) || sb_flt;
// (C6 BTB) W commits a store into the 128 bytes at a fetch-predicted target: that code may have been fetched stale
function fp_wst(input [31:0] l); fp_wst = w_v && w_ready && w_store && (w_lin - l < 32'd128); endfunction
wire x_is_md_f = x_v && (x_cls == C_MD || x_cls == C_AAM);
// X: an I/O access in progress
wire x_io      = x_v && (x_cls == C_OUT || x_cls == C_IN);
// (C13, #39) a plain load (MOV r, [m]: X does nothing with its data) passes X without waiting for it: the data is
// captured as it arrives - in X's cycle into w_res, or later while the load waits in W (w_ldw, a register: W's
// commit, and everything that forwards W's result, waits on it). No read_done in any advance decision.
`ifdef C13_NO_LDPASS
wire x_ldpass  = 1'b0;
`else
wire x_ldpass  = x_v && x_ldw && x_cls == C_MOV && x_mem == M_LD && ~x_wr2 && ~x_ev && ~x_sys && ~x_pf;
`endif
wire x_adv     = x_v && (~x_ldw || x_ldpass) && (~x_io || io_done) && (~x_is_md_f || x_md_fin) && w_ready &&
                 ~((x_fa || x_fb) && w_ldw);
// (C6) a plain store leaves A in the cycle its address is computed (x_lin takes a_lin_c), not a cycle later
`ifdef C6_NO_FASTST
wire a_fastst  = 1'b0;
`else
wire a_fastst  = a_mem == M_ST && ~a_dskip && ~a_ea_haz && (a_am == AM_EA || a_am == AM_STK);
`endif
//------------------------------------------------------------------------------ (#58 step 2b) the memory pipe's port
// One request per cycle, taken (mp_acc) or not - never held: W's store or x87 piece store first, then W's x87 piece
// read, then A's load. Results come back in order; each belongs to the oldest stage waiting for one (W, X, A) - loads
// issue in program order from A and the stages keep it. A flush drops what the pipe holds for the flushed stages.
reg  w_sout, esc_wout, esc_rout;        // W's slow store / x87 piece store / x87 piece read is in the pipe
wire p_wst    = w_store && ~w_wdone && ~w_sout;
wire p_esw    = esc_wbusy && ~esc_wout;
wire p_wsel   = p_wst || p_esw;          // a store on the lines
wire esc_rreq = esc_rd && ~esc_rout;
assign p_wtake = p_wsel && mp_acc;
wire p_rdok   = mp_acc && ~p_wsel && ~esc_rreq && ~flush;      // the port is A's this cycle, and takes it
// A load may go ahead of an older store not in the pipe yet (X's; W's, not taken yet) when no dword of the two
// overlaps by page offset (11:2 - the same physical address always has the same page offset: every alias is caught);
// never ahead of a store to the VGA window (planar accesses act on the latches - their order matters at any offset).
// This replaces ld_st_wait (any store in X stopped every load).
function ovl(input [11:0] l, input [3:0] ll, input [11:0] st, input [3:0] sl);
    reg [9:0] ld, sd; reg lc, l8, sc;
    begin
        ld = l[11:2]; sd = st[11:2];
        l8 = ll > 4'd4; lc = ({ 2'b00, l[1:0] } + ll) > 4'd4; sc = ({ 2'b00, st[1:0] } + sl) > 4'd4;
        ovl = ld == sd || (sc && ld == sd + 10'd1) || ((lc || l8) && ld == sd - 10'd1) || (l8 && ld == sd - 10'd2);
    end
endfunction
wire [31:0] p_xnb   = nbytes(x_msz), p_wnb = nbytes(w_msz), p_anb = nbytes(a_msz);
wire [31:0] p_lda   = a_lin_ok ? a_lin : a_lin_c;
wire [3:0]  p_ldl   = (a_cls == C_DLD || a_cls == C_GLD) ? 4'd8 : p_anb[3:0];
wire        p_sx    = x_v && (x_mem == M_ST || x_mem == M_RMW);
// (T59 LDSPEC) a load whose address is being added (early) goes ahead of a plain store in X - MOV or PUSH, its
// instruction's last micro-op, not a jump, not to the VGA window - without the overlap compare: the compare (on
// a_lin_c, against x_lin) only sets a flag on the store (x_lovl), and W refetches after that store when it is set
// (w_smcr), so the load runs again behind it. The compare was in front of A's advance (T55: the early load waited for
// any store in X - MP3 decoder +2.4 % cycles, all of it a store in X, no real overlap in the benchmark).
// A load that made a store refetch waits for X's store from then on: a "store wait" bit per load EIP (32, hashed),
// set by the refetch, looked up as the load enters A (a_nosp, a register), all cleared every 65,536 cycles - a load that
// keeps reading what the store before it wrote paid ~9 cycles a time for the refetch (cpu_bench pm: +0.8 %).
reg  [31:0] lsw;
reg  [15:0] lsw_t;
reg         a_nosp;
function [4:0] lsw_i(input [31:0] e); lsw_i = e[4:0] ^ e[9:5]; endfunction
wire        p_sxs   = p_sx && x_mem == M_ST && x_last && ~x_pred && ~x_sys && ~x_ev && (x_cls == C_MOV || x_cls == C_PUSH) &&
                      x_lin[31:17] != 15'h0005 && ~a_nosp;
wire        ld_st_wait_p = (p_sx && (x_lin[31:17] == 15'h0005 || (~(p_sxs && ~a_lin_ok) && ovl(p_lda[11:0], p_ldl, x_lin[11:0], p_xnb[3:0])))) ||
                           (p_wst && (w_vga || ovl(p_lda[11:0], p_ldl, w_lin[11:0], p_wnb[3:0]))) ||
                           (st_w && (w_smc_hit || w_drhit));
// every load waits while an x87 instruction with memory pieces is in X or W (its piece reads are W's: the oldest)
wire a_escw_p    = (x_v && x_cls == C_ESC && x_mem != M_LD && x_imm[7:6] != 2'b11) ||
                   (w_v && w_cls == C_ESC && w_mem != M_LD && w_imm[7:6] != 2'b11);
// Forwarding in A: the last store the pipe took as fast (W's own, not x87 / system / VGA), for 8 cycles. A plain load
// in A of exactly its address and size, at its CPL, takes its data with no read of its own - the pipe's store leaves W
// at once, so W's own forward (a_fwd) no longer sees push -> pop. Any other store taken, a slow one, or a flush ends it.
reg         cf_v;
reg  [31:0] cf_lin, cf_d;
reg  [1:0]  cf_msz, cf_cpl;
reg  [2:0]  cf_t;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) cf_v <= 1'b0;
    else if(flush) cf_v <= 1'b0;
    else if(p_wtake) begin
        cf_v <= p_wst && mp_st_fast && w_mem == M_ST && ~w_vga && ~w_sys && ~w_esc && w_msz != 2'd3;
        cf_lin <= w_lin; cf_d <= w_sd; cf_msz <= w_msz; cf_cpl <= cpl; cf_t <= 3'd0;
    end else if(cf_v) begin
        cf_t <= cf_t + 3'd1;
        if(cf_t == 3'd7) cf_v <= 1'b0;
    end
end
// (its own older-store check on the registered address: ld_st_wait_p takes the address A is still adding up, which
// put the adder in front of A's readiness - E4t, -2.1 ns)
wire ld_st_wait_r = (p_sx && (x_lin[31:17] == 15'h0005 || ovl(a_lin[11:0], p_ldl, x_lin[11:0], p_xnb[3:0]))) ||
                    (p_wst && (w_vga || ovl(a_lin[11:0], p_ldl, w_lin[11:0], p_wnb[3:0]))) ||
                    (st_w && (w_smc_hit || w_drhit));
wire a_cfwd = a_v && cf_v && a_lin_ok && ~a_ld_ok && ~a_pf && ~a_rdiss && ~a_dskip && (a_mem == M_LD || a_mem == M_LDA) &&
              a_cls != C_DLD && a_cls != C_GLD && a_cls != C_ESC && ~a_sys && ~ld_st_wait_r && ~a_escw_p &&
              a_lin == cf_lin && a_msz == cf_msz && cpl == cf_cpl;
wire a_ld_go     = a_v && a_needs_ld && (a_lin_ok || a_early) && ~a_ld_ok && ~a_rdiss && ~ld_st_wait_p && ~a_fwd && ~a_escw_p && ~a_cfwd &&
                   ~(~a_lin_ok && a_fwd_maybe);   // A's load request (this cycle)
wire a_take      = a_ld_go && p_rdok;
// (LDSPEC) the load went ahead of X's store and they overlap: the store refetches after itself in W
wire p_lovset    = a_take && ~a_lin_ok && p_sxs && ovl(a_lin_c[11:0], p_ldl, x_lin[11:0], p_xnb[3:0]);
wire [4:0]  lsw_w = lsw_i(w_nxt);
wire [31:0] lsw_set = w_lovr ? (32'd1 << lsw_w) : 32'd0;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin lsw <= 32'd0; lsw_t <= 16'd0; end
    else begin
        lsw_t <= lsw_t + 16'd1;
        lsw <= (lsw_t == 16'hFFFF) ? 32'd0 : (lsw | lsw_set);
    end
end
always @(posedge clk) if(d_take) a_nosp <= lsw[lsw_i(d_eip)];
`ifndef SYNTHESIS
integer c2_lov_n = 0, c2_lovr_n = 0;
always @(posedge clk) begin
    if(p_lovset) c2_lov_n <= c2_lov_n + 1;
    if(w_lovr) c2_lovr_n <= c2_lovr_n + 1;
end
final if(c2_lov_n != 0) $display("[core2] LDSPEC: %0d overlapping early loads, %0d refetches", c2_lov_n, c2_lovr_n);
`endif
// (C13) a plain load leaving A in its issue cycle: with older loads still waiting too (their results come first)
wire p_ldearly   = a_early && a_needs_ld && ~a_ld_ok && ~a_rdiss && ~ld_st_wait_p && ~a_escw_p && ~a_fwd_maybe && p_rdok &&
                   ~w_redir && a_cls == C_MOV && a_mem == M_LD && ~a_wr2 && ~a_ev && ~a_sys;
// (T55) the same, as D sees it: no store in X (p_sx) or W (p_wst already excludes p_rdok; a done store in W for
// a_fwd_maybe) instead of the overlap compares on the address being added - implies p_ldearly
wire p_ldearly_d = a_early && a_needs_ld && ~a_ld_ok && ~a_rdiss && ~(p_sx && ~p_sxs) && ~(st_w && (w_smc_hit || w_drhit)) && ~a_escw_p &&
                   ~(w_v && w_mem == M_ST) && p_rdok &&
                   ~w_redir && a_cls == C_MOV && a_mem == M_LD && ~a_wr2 && ~a_ev && ~a_sys;
assign mp_wr     = p_wsel;
assign mp_req    = p_wsel || esc_rreq || a_ld_go;
assign mp_addr   = p_wsel ? wr_addr : rd_addr;
assign mp_len    = p_wsel ? { 1'b0, wr_len } : rd_len;
assign mp_wdata  = wr_data;
assign mp_slow   = 1'b0;
assign mp_rmw    = ~p_wsel && rd_rmw;      // (the pipe checks write permission: fast on a dirty, writable entry)
assign mp_sa     = wr_addr; assign mp_sa_len = { 1'b0, wr_len }; assign mp_sa_cpl = wr_cpl;
// the store look-ahead (its TLB verdict is registered): W's store until it is taken, then the store in X - which is
// decided when it reaches W and goes in its first cycle there
wire p_lax       = ~p_wsel || mp_acc;
assign mp_la     = p_lax ? x_lin : wr_addr;
assign mp_la_len = p_lax ? p_xnb[3:0] : { 1'b0, wr_len };
assign mp_la_cpl = p_lax ? (x_sys ? 2'd0 : cpl) : wr_cpl;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin w_sout <= 1'b0; esc_wout <= 1'b0; esc_rout <= 1'b0; end
    else begin
        if(p_wtake && p_wst && ~mp_st_fast) w_sout <= 1'b1;
        else if(mp_st_done || mp_st_pf || mp_st_ac) w_sout <= 1'b0;
        if(p_wtake && p_esw && ~mp_st_fast) esc_wout <= 1'b1;
        else if(mp_st_done || mp_st_pf || mp_st_ac) esc_wout <= 1'b0;
        if(esc_rreq && ~p_wsel && mp_acc) esc_rout <= 1'b1;
        else if(esc_rout && (mp_ld_done || mp_ld_pf || mp_ld_ac)) esc_rout <= 1'b0;
    end
end
assign p_flush = flush;
// (C7) a load's data goes to X in the cycle the memory unit delivers it (a_ldnow), not a cycle later from a_ld:
// load 3 -> 2 cycles. `C7_NO_LDNOW` builds without it.
`ifdef C7_NO_LDNOW
wire a_ldnow   = 1'b0;
wire a_ldnow_d = 1'b0;
`else
// (C7b) a load leaves A once its read is issued (a_rdiss, a register): the data goes into X's operand registers
// as it arrives - in the same cycle on an L1 hit, later (X waits, x_ldw) otherwise. read_done no longer decides A's
// (or anything's) advance: C3q7's version (a_ldnow = a_rdiss && read_done in a_rdy) failed timing by 1.36 ns.
`ifdef C7_NO_LDNOW
wire a_ldnow   = 1'b0;
`else
// (C13) a plain load also leaves A in its issue cycle (an early load: address computed now; no store in W, so no
// forwarding compare; decided from stage registers): it passes X too, A is free for the next instruction
`ifdef C13_NO_LDPASS
wire a_ldearly = 1'b0;
wire a_ldearly_d = 1'b0;
`else
// (T55 round 3) A's own early load takes D's address-free condition too (no store in X / W instead of the overlap
// compares on a_lin_c): the compares were still in front of a_ldnow -> X's operand registers (-0.54 ns). With a store
// in X the load issues once its address is registered (a_lin_ok: the compares then on a_lin), a cycle later.
wire a_ldearly = p_ldearly_d;
wire a_ldearly_d = p_ldearly_d;
`endif
// (M2) a plain load offered on the second port: the main port's read (an older load passing X / W) is in the TLB
// (MEMPIPE: no second port - the memory pipe takes a request every cycle on the main one)
wire a_own     = ~(x_v && x_ldw) && ~(w_v && w_ldw);     // (M2) a completion now is A's (no older load waits)
wire a_ldnow   = (a_v && a_needs_ld && ~a_ld_ok && ~a_pf && a_rdiss && ~x_ldw && a_cls != C_DLD && a_cls != C_GLD) || a_ldearly;
wire a_ldnow_d = (a_v && a_needs_ld && ~a_ld_ok && ~a_pf && a_rdiss && ~x_ldw && a_cls != C_DLD && a_cls != C_GLD) || a_ldearly_d;
`endif
`endif
wire [31:0] a_ldv_lo = a_ld_ok ? a_ld : a_cfwd ? msk(cf_d, a_msz) : msk(w_sd, a_msz);   // (a_ld_ok, a_cfwd or a_fwd; a_ldnow: x_ldd)
wire [31:0] a_ldv_hi = a_ld_hi;
wire a_rdy     = a_v && ~a_src_haz && (~a_needs_lin || a_lin_ok || a_fastst || a_ldearly) && (~a_needs_ld || a_ld_ok || a_pf || a_ldnow || a_fwd || a_cfwd);
wire a_adv     = a_rdy && (~x_v || x_adv);
// (T55) A's advance as D sees it: the early load without its address compares (a_lin_c against the stores in X / W,
// a_fwd_maybe) - the AGU adder -> ovl -> a_adv -> d_take -> D / fetch chain failed 55 MHz by ~1 ns. a_adv_d implies
// a_adv; D waits a cycle when an early load leaves A with a store in X or W (A is then empty for that cycle).
wire a_rdy_d   = a_v && ~a_src_haz && (~a_needs_lin || a_lin_ok || a_fastst || a_ldearly_d) &&
                 (~a_needs_ld || a_ld_ok || a_pf || a_ldnow_d || a_fwd || a_cfwd);
wire a_adv_d   = a_rdy_d && (~x_v || x_adv);
// hardware interrupts: taken by D between instructions with the pipeline empty (IF and the shadow are then
// final); D holds the next instruction back while an interrupt is asked for and IF is or may become 1
wire pipe_empty = ~a_v && ~x_v && ~w_v && ~sb_v;     // (and no buffered store unconfirmed)
wire if_may    = f_if || (a_v && (a_cls == C_FLAG || a_cls == C_WRF)) || (x_v && (x_cls == C_FLAG || x_cls == C_WRF)) ||
                 (w_v && (w_cls == C_FLAG || w_cls == C_WRF));
// (not while a shadow is active: the next instruction must go through first - holding it would deadlock)
// The STI / MOV SS shadow seen from D: d_sh = the next instruction D issues is the shadowed one (it must go). After it,
// D holds the following instruction for an interrupt even while W's int_shadow is still set (the shadowed instruction
// not retired yet) - else STI; JMP; CLI (VMM's wait loop) never lets an interrupt in once JMP no longer flushes the
// pipe. int_take still waits for int_shadow to clear.
reg  d_sh;
wire d_shset = ~d_2b && (d_op == 8'hFB || d_op == 8'h17 || (d_op == 8'h8E && d_rf == 3'd2));   // STI, POP SS, MOV SS
// Single-step (TF): an instruction that starts with TF set is followed by #DB (vector 1, a trap: the return address is
// the next instruction, DR6.BS set), ahead of an external interrupt. While TF is set D issues one instruction at a time
// (it waits at each instruction boundary for the pipeline to empty), so TF at the start of an instruction is f_tf when
// D issues it; W notes the trap as the instruction's last micro-op commits (ss_pend, TF at its start: efl_ckpt) and D
// delivers it at the boundary like an interrupt. An EFLAGS write that turns TF on (POPF) refetches what follows
// (w_tfon, as a store into fetched code does), so those instructions come one at a time; IRET's far return refetches
// anyway. After MOV SS / POP SS (and STI with IF clear: int_shadow) the trap waits for the next instruction too.
// An instruction that faults, INT n and event micro-ops do not trap. (Windows' VMM returns to a DPMI program with
// TF set and IF clear to get control back after one instruction: without the trap the program ran on with
// interrupts off - Doom started from an MS-DOS Prompt hung waiting for its timer, 5 Dec 2026.)
reg  ss_pend;
wire w_ssn     = w_last && ~w_ev && (w_first ? f_tf : efl_ckpt[8]);   // W: this instruction is followed by #DB
// STI with IF clear, MOV / POP SS: the next instruction is shadowed (no interrupt, no single-step trap before it)
wire w_shset   = (w_cls == C_FLAG && w_fn[3:0] == 4'hB && ~f_if) || ((w_cls == C_MOVS || w_cls == C_SEGW) && w_fn[2:0] == SS);
wire ss_hold   = ~ev_pend && d_k == 7'd0 && ((ss_pend && ~int_shadow) || (f_tf && ~pipe_empty));
wire ss_take   = ss_pend && ~ev_pend && d_k == 7'd0 && pipe_empty && ~int_shadow && ~flush && ~stopped;
`ifdef DIFF_REC
// (sim only: sim/pc_soc DIFF_REC, the differential record for core 3's replay) no interrupt between the elements of a
// REP string - core 3 takes one only where an instruction ends: rec_rmid is set while a REP string loops (a REP end
// micro-op committed taken), cleared where the instruction ends and by an event (a fault inside the string)
reg  rec_rmid = 1'b0;
wire rec_cmt = w_v && w_ready && ~w_fault && ~w_spf && ~esc_nm && ~esc_mf;
always @(posedge clk)
    if(!rst_n || ev_pend) rec_rmid <= 1'b0;
    else if(rec_cmt && w_cls == C_REPEND && w_taken) rec_rmid <= 1'b1;
    else if(rec_cmt && (w_last || (w_cls == C_REPCK && w_taken))) rec_rmid <= 1'b0;
wire int_hold  = interrupt_do && ~ev_pend && d_k == 7'd0 && if_may && ~d_sh && ~ss_pend && ~rec_rmid;
`else
wire int_hold  = interrupt_do && ~ev_pend && d_k == 7'd0 && if_may && ~d_sh && ~ss_pend;
`endif
wire int_take  = int_hold && pipe_empty && f_if && ~int_shadow && ~flush && ~stopped;
// D redirect: a direct JMP / CALL, and a backward Jcc / LOOP (predicted taken; W refetches the next instruction if
// not) - nothing else in flight from D's own redirects
wire d_isret = ~d_2b && (d_op == 8'hC3 || d_op == 8'hC2);
wire d_iscall = ~d_2b && (d_op == 8'hE8 || (d_op == 8'hFF && d_rf == 3'd2));
// (C9) near indirect JMP / CALL r/m: a fetch prediction of the indirect kind is taken on trust - the jump micro-op
// (the instruction's last) carries its target and W checks it (w_pmatch, as for RETs); W trains the BTB (w_itr)
wire d_isind = ~d_2b && d_op == 8'hFF && (d_rf == 3'd2 || d_rf == 3'd4);
wire [31:0] ras_top = ras[ras_sp - 3'd1];
(* dont_touch = "true" *) wire [31:0] dr_l_ras = dbase(sd[CS]) + ras_top;
wire [31:0] ras_2nd = ras[ras_sp - 3'd2];
// (C8) the return address a RET fetched now will find on top of the return stack when it reaches D2: D2's stack with
// the CALL / RETs between fetch and D2 applied, youngest first - the FIFO's predictions (fp1, the head), the buffer's
// (n_fp) and D2's own instruction (by its opcode: a CALL / RET D2 redirected itself is on the right path). An
// unpredicted CALL / RET in the queue or the buffer is not counted: D2 or W redirects at it, so what fetch does after
// it is dropped anyway. Up to one pop beyond those CALLs is read from the stack (ras_2nd); more: unknown (no hit).
// Wrong in odd cases (an operand-size-prefixed CALL, a wrapped 16-bit return address): D2 checks every prediction.
always @* begin : rxs
    reg f; reg [2:0] c;
    f = 1'b0; c = 3'd0; rx_c = 32'd0;
    if(~fp_pop && fp_n == 2'd2) begin
        if(fpk1[1]) c = c + 3'd1;
        else if(fpk1[0]) begin if(c == 3'd0) begin f = 1'b1; rx_c = fpe1; end else c = c - 3'd1; end
    end
    if(fh_v && ~f) begin
        if(fh_k[1]) c = c + 3'd1;
        else if(fh_k[0]) begin if(c == 3'd0) begin f = 1'b1; rx_c = fh_e; end else c = c - 3'd1; end
    end
    if(n_v && n_fp && ~f) begin
        if(n_fpk[1]) c = c + 3'd1;
        else if(n_fpk[0]) begin if(c == 3'd0) begin f = 1'b1; rx_c = n_fpe; end else c = c - 3'd1; end
    end
    if(d_ready && ~f) begin
        if(d_isret) c = c + 3'd1;
        else if(d_iscall) begin if(c == 3'd0) begin f = 1'b1; rx_c = d_op32 ? nxt : { 16'd0, nxt[15:0] }; end else c = c - 3'd1; end
    end
    if(~f) rx_c = c[0] ? ras_2nd : ras_top;
    rx_okc = f || (c == 3'd0 && ras_n != 4'd0) || (c == 3'd1 && ras_n >= 4'd2);
end
// RET: redirected as its first micro-op (the pop) issues - the target comes from the return stack, so the refill
// overlaps the stack load; its jump micro-op then carries the prediction (d_rp, d_rtgt) for W's check
reg         d_rp;
reg  [31:0] d_rtgt;
// Jcc / LOOP prediction (C6): 256 two-bit counters by the instruction's EIP (distributed RAM: one read address for D,
// one for W's update). Read as D1 hands the instruction to D2 (d_bctr); taken when strongly / weakly taken, and in
// the initial weakly-not-taken state (01) by the static rule (backward taken). Updated as the branch retires.
reg  [1:0]  bht [0:255];
reg  [1:0]  d_bctr;
integer     bi;
initial for(bi = 0; bi < 256; bi = bi + 1) bht[bi] = 2'b01;
wire        d_cond = (~d_2b && (d_op[7:4] == 4'h7 || d_op[7:2] == 6'b111000)) || (d_2b && d_op[7:4] == 4'h8);
wire        d_btaken = d_bctr[1] || (d_bctr == 2'b01 && rel[31]);
wire d_retearly = d_take && d_isret && d_k == 7'd0 && ras_n != 4'd0 && dr_n != 2'd2 && ~ev_pend && ~d_lock;
wire d_retjmp   = d_isret && d_k == 7'd1 && d_rp;          // the RET's jump micro-op, predicted
`ifdef C14_NO_RETFUSE
wire d_retfuse  = 1'b0;
`else
wire d_retfuse  = d_retearly;                               // (C14) the fused RET carries its own prediction
`endif
wire d_jpred = ~ev_pend && dr_n != 2'd2 && ~d_lock &&
               ((~d_2b && (d_op == 8'hE8 || d_op == 8'hE9 || d_op == 8'hEB)) ||
                (d_btaken && d_cond));
// REP string fast path: D loops on the element micro-ops; the REP end is "predicted taken" (W flushes only when the
// string ends). Not with an interrupt asked for or TF (D ends the instruction: the REP end redirects, as before)
wire d_strop = ~d_2b && ((d_op[7:4] == 4'hA && d_op[3:2] != 2'b00 && d_op[3:1] != 3'b100) || d_op[7:2] == 6'b011011);   // A4-A7 AA-AF 6C-6F
wire d_rloop = d_strop && str_rep && ~io_need && d_kx == str_last && ~ev_pend && ~interrupt_do && ~f_tf && ~d_lock &&
               ~(d_mvsb && d_mv4 && d_mvn <= 11'd1);     // (C10: the dword run's last element ends the loop)
wire d_ipred = d_isind && u_last && d_fp && ~d_fpb && d_fpk[2] && ~ev_pend && dr_n != 2'd2 && ~d_lock;
wire d_iredir = d_take && d_ipred;                          // (fetch is already at the target: a dr entry, no refetch)
wire d_pred  = d_jpred || d_rloop || d_retjmp || d_ipred;
wire [31:0] d_ptgt = d_retjmp ? d_rtgt : d_ipred ? d_fpt : jtgt;
wire d_redir = d_take && d_jpred;
// (C6 BTB) the fetch already went to this jump's target: D2 issues it with no refetch
wire d_fpok  = d_fp && ~d_fpb && d_fpt == jtgt;
// (C8) a RET the fetch predicted: right when it goes to the return stack's top (D2's own return prediction)
wire d_rfok  = d_fp && ~d_fpb && d_fpt == ras_top;
// fetch predicted a branch here but D2 does not take one: the bytes after it are the wrong ones - refetch at nxt
wire d_fpfix = d_take && d_fp && ~d_jpred && ~d_retearly && ~(d_isind && d_fpk[2]) && ~ev_pend && d_k == 7'd0 && ~d_sub;
// a code fault at the queue's end with nothing left to run: deliver it (or, C6 BTB, refetch - see qf_r)
wire qf_go   = qf_r && qfault != 4'd0 && ~d_ready && ~n_v && pipe_empty && ~ev_pend && ~flush && ~stopped;
// an instruction that runs past a fetch prediction's cut: refetch it from its start
wire d_fxfix = d_ready && d_fx && ~ev_pend && ~flush && ~w_redir && ~stopped;
// D1 -> D2: D2 is empty, or finishes its instruction this cycle
wire d2_done = d_take && u_last && ~ev_pend && ~d_rloop;
always @(posedge clk)
    if(!rst_n || w_redir || flush || (d_evw && pipe_empty)) d_evw <= 1'b0;
    else if(d_take && u_last && ev_pend && ~d_split && ~d_rloop) d_evw <= 1'b1;
wire d1_rest = consume == 5'd0 && ~stopped && ~d_evw && ~flush && ~w_redir && ~n_v && ~pr_reset;
// (timing) the full decoder's ready, registered: an instruction outside the fast-length table goes a cycle after
// the decoder found it complete (the queue head unchanged since), so d1_go's enables and the memory unit's
// code_wait no longer wait for 16 queue bytes through the whole decoder
reg  q_rdy_r;
wire d1_go   = (q_rdy_r || fl_ok) && d1_rest;     // (fl_ok: the bytes of a known-length instruction are all there)
wire d1_fast = fl_ok && d1_rest;                  // the queue shift's own term: no full decoder in its path
// the instruction D1 takes against the oldest fetch prediction (registered only: not in d1_go's path)
// (timing) the FIFO drops a used prediction a cycle later (fp_pop); meanwhile D1 looks at the next entry (fh_*)
wire       fh_v = fp_pop ? fp_n == 2'd2 : fp_n != 2'd0;
wire [31:0] fh_e = fp_pop ? fpe1 : fpe0;
wire [2:0] fh_k = fp_pop ? fpk1 : fpk0;
wire [31:0] fh_t = fp_pop ? fpt1 : fpt0;
wire [31:0] fh_l = fp_pop ? fpl1 : fpl0;
wire       fh_b = fp_pop ? fpb1 : fpb0;
wire       fh_w = fp_pop ? fpw1 : fpw0;
wire [5:0] fp_dist = fh_e[5:0] - q_eip[5:0];
wire       q_fpm = fh_v && fp_dist == { 1'b0, q_need };    // ends at the cut: the predicted branch
wire       q_fpx = fh_v && fp_dist <  { 1'b0, q_need };    // runs past it: bytes after the cut are wrong
// x87 ESC / FWAIT: issued only with the pipeline empty, and nothing after it until it retires (W runs it) -
// except (#53) an ESC behind ESCs: it does nothing before W (A computes its address, loads nothing), so it may wait
// in A / X while the one in W runs and start the cycle that one retires (back-to-back x87 code: ~5 -> ~3 cycles an
// instruction). Not FWAIT, and nothing behind FNSTSW AX (it writes AX outside the register write-back); FNSTSW AX
// itself may queue (it waits for the FPU and writes AX when it retires). (Timing: d_take is on the fetch queue's
// path - the D side tests only the class and fn, decoded early; the stage side is registers)
wire esc_in_pipe = (a_v && a_cls == C_ESC) || (x_v && x_cls == C_ESC) || (w_v && w_cls == C_ESC);
function esc_q(input v, input [5:0] c, input [4:0] f, input [31:0] im);   // a stage that an ESC may queue behind
    esc_q = ~v || (c == C_ESC && f == 5'd0 && im[10:0] != 11'h7E0);
endfunction
`ifdef C4_NO_ESCMIX
wire esc_qall    = esc_q(a_v, a_cls, a_fn, a_imm) && esc_q(x_v, x_cls, x_fn, x_imm) && esc_q(w_v, w_cls, w_fn, w_imm);
wire esc_rall    = 1'b0;
`else
// (#56 phase 4) integer and x87 code interleave: an ESC may also queue behind other instructions (it still does
// nothing before W, and W checks #NM / #MF once all older ones have retired); an instruction that is not an ESC may
// follow ESCs that do not touch memory in W (register forms: no pieces on the read / write port) and are not
// FNSTSW AX / FWAIT
function esc_b(input v, input [5:0] c, input [4:0] f, input [31:0] im);   // a stage an ESC may queue behind
    esc_b = ~v || c != C_ESC || (f == 5'd0 && im[10:0] != 11'h7E0);
endfunction
function esc_r(input v, input [5:0] c, input [4:0] f, input [31:0] im);   // a stage anything may queue behind
    esc_r = ~v || c != C_ESC || (f == 5'd0 && im[7:6] == 2'b11 && im[10:0] != 11'h7E0);
endfunction
wire esc_qall    = esc_b(a_v, a_cls, a_fn, a_imm) && esc_b(x_v, x_cls, x_fn, x_imm) && esc_b(w_v, w_cls, w_fn, w_imm);
wire esc_rall    = esc_r(a_v, a_cls, a_fn, a_imm) && esc_r(x_v, x_cls, x_fn, x_imm) && esc_r(w_v, w_cls, w_fn, w_imm);
`endif
// (timing) an x87 instruction, from the opcode: exactly the generator's C_ESC (fn 0: D8-DF, fn 1: FWAIT) when no event
// is pending (no later override touches these opcodes) - so d_take and the redirects behind it do not wait for the
// whole micro-op generator (u_cls)
wire d_escop     = ~d_2b && d_op[7:3] == 5'b11011;
wire d_isesc     = d_escop || (~d_2b && d_op == 8'h9B);
wire esc_follow  = ~ev_pend && d_escop && esc_qall;
// synthesis translate_off
always @(posedge clk) if($test$plusargs("mptrace") && (read_done || mp_acc))
    $display("[c2] %0t rdone %b acc %b | a_v %b a_rdiss %b | x_v %b x_ldw %b x_ldpass %b | w_v %b w_ldw %b w_store %b | flush %b redir %b req %b a_ld_go %b",
             $time, read_done, mp_acc, a_v, a_rdiss, x_v, x_ldw, x_ldpass, w_v, w_ldw, w_store, flush, w_redir, mp_req, a_ld_go);
always @(posedge clk) if($test$plusargs("memseq") && mp_req && mp_wr)
    $display("[wreq] %0t eip %h ev %b sb %b esc %b w_store %b wdone %b | %h %0d %h | done %b", $time, w_eip, w_ev, sb_v, esc_wr, w_store, w_wdone, wr_addr, wr_len, wr_data, write_done);
// synthesis translate_on
// synthesis translate_off
always @(posedge clk) if (rst_n && d_ready && ~ev_pend && (d_isesc != (u_cls == C_ESC) || (d_isesc && d_escop != (u_fn == 5'd0))))
    $display("core2: ERROR: ESC opcode decode differs from the generator (op %h 2b %b cls %0d fn %0d)", d_op, d_2b, u_cls, u_fn);
// synthesis translate_on
// an SS write in flight: D decodes with the stack size of SS's descriptor - wait for it
function ssw(input v, input [5:0] c, input [4:0] f); ssw = v && (c == C_MOVS || c == C_SEGW) && f[2:0] == SS; endfunction
wire ss_in_pipe  = ssw(a_v, a_cls, a_fn) || ssw(x_v, x_cls, x_fn) || ssw(w_v, w_cls, w_fn);
wire wrf_in_pipe = (a_v && a_cls == C_WRF) || (x_v && x_cls == C_WRF) || (w_v && w_cls == C_WRF);
wire d_iopl_op   = ~d_2b && (d_op == 8'hFA || d_op == 8'hFB || d_op == 8'h9C || d_op == 8'h9D || d_op == 8'hCD || d_op == 8'hCF || is_io);
wire d_pmret     = pm_now && ~ev_pend && ~d_2b && (d_op == 8'hCB || d_op == 8'hCA || d_op == 8'hCF || d_op == 8'hEA || d_op == 8'h9A ||
                                                  (d_op == 8'hFF && (d_rf == 3'd3 || d_rf == 3'd5) && ~rm_reg));
// (C10) REP MOVSB: its first micro-op waits for the decision (the pipeline drained: the registers are architectural)
`ifdef C10_NO_MOVSB4
wire mv_wait = 1'b0;
`else
wire mv_wait = d_ready && d_mvsb && d_kx == 7'd0 && mv_st != 2'd2;
`endif
wire [2:0]  mv_sseg = d_segv ? d_seg : DS;
wire [12:0] mv_rs  = 13'h1000 - { 1'b0, mv_ls[11:0] };         // bytes to the end of the page (1 - 4096)
wire [12:0] mv_rd  = 13'h1000 - { 1'b0, mv_ld[11:0] };
wire [16:0] mv_ws  = 17'h10000 - { 1'b0, mv_si[15:0] };         // (16-bit addresses) bytes to the wrap
wire [16:0] mv_wd  = 17'h10000 - { 1'b0, mv_di[15:0] };
wire [32:0] mv_qs  = { 1'b0, mv_lims } - { 1'b0, mv_si } + 33'd1; // bytes to the segment limit (negative: none)
wire [32:0] mv_qd  = { 1'b0, mv_limd } - { 1'b0, mv_di } + 33'd1;
function [10:0] mv_cap(input [32:0] v); mv_cap = v[32] ? 11'd0 : (v[31:12] != 20'd0) ? 11'd1024 : { 1'b0, v[11:2] }; endfunction
wire [10:0] mv_n1 = mv_cap({ 20'd0, mv_rs }) < mv_cap({ 20'd0, mv_rd }) ? mv_cap({ 20'd0, mv_rs }) : mv_cap({ 20'd0, mv_rd });
wire [10:0] mv_n2 = mv_cap({ 1'b0, mv_cx }) < mv_n1 ? mv_cap({ 1'b0, mv_cx }) : mv_n1;
// (T59) in two steps (mv_st 1 -> 3 -> 2: one more cycle per REP MOVSB): the six minimums in a row from mv_cx were
// -0.23 ns at 58.8 MHz. Step 1 registers the page / count minimum (mv_h1), the 16-bit wrap minimum (mv_h2) and the
// segment limit minimum (mv_h3); step 2 combines them.
wire [10:0] mv_w2 = mv_cap({ 16'd0, mv_ws }) < mv_cap({ 16'd0, mv_wd }) ? mv_cap({ 16'd0, mv_ws }) : mv_cap({ 16'd0, mv_wd });
wire [10:0] mv_q2 = mv_cap(mv_qs) < mv_cap(mv_qd) ? mv_cap(mv_qs) : mv_cap(mv_qd);
reg  [10:0] mv_h1, mv_h2, mv_h3;
wire [10:0] mv_n4 = mv_a32 ? mv_h1 : (mv_h2 < mv_h1 ? mv_h2 : mv_h1);
wire [10:0] mv_n  = mv_h3 < mv_n4 ? mv_h3 : mv_n4;
wire [31:0] mv_dif = mv_ld - mv_ls;
always @(posedge clk) begin
    if(!rst_n || flush || w_redir) mv_st <= 2'd0;
    else if(mv_st == 2'd0) begin
        if(d_ready && d_mvsb && d_kx == 7'd0 && pipe_empty) begin
            mv_a32 <= d_ad32; mv_df <= f_df;
            mv_cx <= d_ad32 ? r[1] : { 16'd0, r[1][15:0] };
            mv_si <= d_ad32 ? r[6] : { 16'd0, r[6][15:0] };
            mv_di <= d_ad32 ? r[7] : { 16'd0, r[7][15:0] };
            mv_ls <= dbase(sd[mv_sseg]) + (d_ad32 ? r[6] : { 16'd0, r[6][15:0] });
            mv_ld <= dbase(sd[ES]) + (d_ad32 ? r[7] : { 16'd0, r[7][15:0] });
            mv_lims <= dlimit(sd[mv_sseg]); mv_limd <= dlimit(sd[ES]);
            mv_ed <= (~sd[mv_sseg][43] && sd[mv_sseg][42]) || (~sd[ES][43] && sd[ES][42]);
            mv_st <= 2'd1;
        end
    end
    else if(mv_st == 2'd1) begin
        mv_h1 <= mv_n2; mv_h2 <= mv_w2; mv_h3 <= mv_q2;
        mv_st <= 2'd3;
    end
    else if(mv_st == 2'd3) begin
        d_mvn <= mv_n;
        // (not in the VGA window, linear A0000-BFFFF: a planar byte read loads the latches, a write in write mode 1 stores
        //  them - VGA.DRV copies the cursor's save-under with REP MOVSB; dwords stored one byte's latches four times)
        d_mv4 <= ~mv_df && ~mv_ed && mv_n != 11'd0 && ~(mv_dif >= 32'd1 && mv_dif <= 32'd3) &&
                 mv_ls[31:17] != 15'h0005 && mv_ld[31:17] != 15'h0005;
        mv_st <= 2'd2;
    end
    else begin
        if(d_take && d_mvsb && d_kx == str_last) begin
            d_mvn <= d_mvn - 11'd1;
            if(~d_rloop) mv_st <= 2'd0;                         // this REP instance ends in D
        end
    end
end
wire d_take    = (ev_pend ? (~cr0_pe || pipe_empty)                      // (event micro-ops in protected mode: one at a time)
                          : (d_ready && ~d_fx && ~(d_fp && dr_n == 2'd2) && ~d_too_long && ~halted && ~int_hold && ~ss_hold &&
                             (~d_isesc || pipe_empty || esc_follow) && (~d_pmret || pipe_empty))) &&
                 (~esc_in_pipe || esc_follow || (~d_isesc && esc_rall)) && ~ss_in_pipe && ~(wrf_in_pipe && d_iopl_op && cr0_pe && ~ev_pend) && ~stopped && ~flush && ~w_redir && (~a_v || a_adv_d) && ~d_evw && ~mv_wait;

// the address unit (A): segment base + (base + index * scale + disp) wrapped to the address / stack size
wire [31:0] a_rbv    = r[a_rb[2:0]];
wire [31:0] a_bt_off = a_sz == SZ32 ? ({ {3{a_rbv[31]}}, a_rbv[31:3] } & 32'hFFFFFFFC) : ({ {19{a_rbv[15]}}, a_rbv[15:3] } & 32'hFFFFFFFE);
wire [31:0] a_off  = (a_ea_b ? a_basev : 32'd0) + (a_xlat ? { 24'd0, r[0][7:0] } : a_ea_i ? r[a_ea_idx] << a_ea_sc : 32'd0) + a_disp +
                     (a_bto ? a_bt_off : 32'd0);
wire        a_w32  = a_am == AM_STK ? stack32 : a_ad32;
wire [15:0] a_selv  = rdsz(rb_raw, rb_h8, a_rb, SZ16);                  // AM_DESC: the selector (in B)
wire        a_dskip = a_am == AM_DESC && (a_selv[15:2] == 14'd0 || dout(a_selv));   // null / beyond the table: no access
wire [31:0] a_lin_c = a_am == AM_LIN ? a_disp + (a_ea_i ? t[6] : 32'd0) :
                      a_am == AM_DESC ? (a_selv[2] ? dbase(ldtr_d) : gdtr_base) + { 16'd0, a_selv[15:3], 3'b000 } + a_disp :
                      dbase(sd[a_seg]) + (a_w32 ? a_off : { 16'd0, a_off[15:0] });

// X: the ALU (flags from W when W writes them this cycle)
wire [5:0]  w_fl_new = (aflags & ~w_fmask) | (w_flags & w_fmask);
// EFLAGS after W's micro-op: what W commits, and what X sees (W -> X bypass)
reg  [31:0] w_efl_new;
assign w_tfon = w_v && w_efl && w_efl_new[8] && ~f_tf;
wire [31:0] efl_pm_m;
always @(*) begin
    w_efl_new = eflags;
    if(w_fw) { w_efl_new[11], w_efl_new[7], w_efl_new[6], w_efl_new[4], w_efl_new[2], w_efl_new[0] } = w_fl_new;
    if(w_cls == C_FLAG) case(w_fn[3:0])
        4'h5: w_efl_new[0] = ~eflags[0];  4'h8: w_efl_new[0] = 1'b0;  4'h9: w_efl_new[0] = 1'b1;
        4'hA: w_efl_new[9] = 1'b0;        4'hB: w_efl_new[9] = 1'b1;  4'hC: w_efl_new[10] = 1'b0; 4'hD: w_efl_new[10] = 1'b1;
        default: ;
    endcase
    if(w_efl && w_fn[3:0] == 4'd11) w_efl_new = (eflags & ~32'h00277FD5) | (w_res & 32'h00277FD5);   // (bit 21 ID: toggles - CPUID present)
    else if(w_efl && w_fn[3]) w_efl_new = (eflags & ~efl_pm_m) | (w_res & efl_pm_m);
    else if(w_efl && w_fn[2]) w_efl_new = eflags & ~(32'h00034100 | (ev_igate ? 32'h00000200 : 32'd0));   // PM event: TF NT RF VM (IF)
    else if(w_efl) case(w_fn[1:0])              // SAHF / POPF 16 / POPF 32 (real mode: everything but VM; RF cleared)
        2'd0:    w_efl_new = (eflags & ~32'h000000D5) | (w_res & 32'h000000D5);
        2'd1:    w_efl_new = (eflags & ~32'h00007FD5) | (w_res & 32'h00007FD5);
        2'd2:    w_efl_new = ((eflags & ~32'h00247FD5) | (w_res & 32'h00247FD5)) & ~32'h00010000;
        default: w_efl_new = eflags & ~32'h00040300;                // event delivery: IF = TF = AC = 0
    endcase
    w_efl_new[1] = 1'b1;
end
assign efl_pm_m = (w_fn[1] ? 32'h00244DD5 : 32'h00004DD5) | (cpl == 2'd0 ? 32'h3000 : 32'd0) | (cpl <= f_iopl ? 32'h200 : 32'd0);
wire [31:0] x_efl = w_v ? w_efl_new : eflags;
wire [5:0]  x_fin = { x_efl[11], x_efl[7], x_efl[6], x_efl[4], x_efl[2], x_efl[0] };
wire [31:0] alu_r;
wire [5:0]  alu_f, alu_m;
// (area, 5 Dec 2026) X's address / counter arithmetic through one adder: x_a + an addend chosen by the class (was
// seven adders, each muxed into w_res / w_res2 separately)
reg  [31:0] x_add;
always @(*) begin
    case(x_cls)
    C_ADDNF:          x_add = x_b;
    C_PUSH, C_CALL:   x_add = 32'd0 - nbytes(x_msz);
    C_IOCHK:          x_add = { 19'd0, x_b[15:3] };
    C_SADV, C_MOV:    x_add = x_efl[10] ? 32'd0 - nbytes(x_msz) : nbytes(x_msz);
    C_REPEND:         x_add = x_fn[2] ? 32'hFFFFFFFC : 32'hFFFFFFFF;
    C_LOOP:           x_add = 32'hFFFFFFFF;
    C_POP:            x_add = nbytes(x_msz) + x_imm;
    default:          x_add = 32'd0;
    endcase
end
wire [31:0] x_sum = x_a + x_add;
cpu_alu alu(.op(x_fn), .sz(x_sz), .a(x_a), .b(x_b), .cnt(x_shc), .flags_in(x_fin), .result(alu_r), .flags_out(alu_f), .fmask(alu_m));
function signed [32:0] sx(input [31:0] v, input [1:0] sz); sx = sz == SZ32 ? { v[31], v } : { {17{v[15]}}, v[15:0] }; endfunction
wire        bound_out = sx(x_a, x_sz) < sx(x_b, x_sz) || sx(x_a, x_sz) > sx(x_c, x_sz);
// X: the protection unit - a descriptor {x_c, x_a} for segment register x_fn[2:0], selector x_b
wire [63:0] x_desc   = { x_c, x_a };
wire [15:0] x_sel    = x_b[15:0];
wire        x_null   = x_sel[15:2] == 14'd0;
wire [1:0]  xd_dpl   = x_desc[46:45];
wire        xd_code  = x_desc[43], xd_conf = x_desc[42], xd_rw = x_desc[41];
wire [2:0]  x_sg     = x_fn[2:0];
wire [1:0]  x_cpl    = x_cplov ? x_imm[1:0] : cpl;                                   // (an outer return checks SS at the new CPL)
wire        xseg_bad = ~x_desc[44] ||                                                  // a system descriptor
    (x_sg == SS ? (xd_code || ~xd_rw || x_sel[1:0] != x_cpl || xd_dpl != x_cpl) :
     x_sg == CS ? ((x_ev || x_cplov) ? 1'b0 : x_ret ? (~xd_code || x_sel[1:0] < cpl || (xd_conf ? xd_dpl > x_sel[1:0] : xd_dpl != x_sel[1:0]))
                         : (~xd_code || (xd_conf ? xd_dpl > cpl : ((x_sel[1:0] > cpl && ~x_ev) || xd_dpl != cpl)))) :
                  ((xd_code && ~xd_rw) || ((~xd_code || ~xd_conf) && (xd_dpl < cpl || xd_dpl < x_sel[1:0]))));
// a task switch's segment load (C_SEGW fn[4:3] = 01; x_cpl = the new CS's RPL): the rules behind #TS
wire        ts_sbad  = ~x_desc[44] ||
    (x_sg == CS ? (~xd_code || (xd_conf ? xd_dpl > x_sel[1:0] : xd_dpl != x_sel[1:0])) :
     x_sg == SS ? (xd_code || ~xd_rw || xd_dpl != x_cpl || x_sel[1:0] != x_cpl) :
                  ((xd_code && ~xd_rw) || ((~xd_code || ~xd_conf) && (xd_dpl < x_cpl || xd_dpl < x_sel[1:0]))));
// LAR / LSL / VERR / VERW (x_fn: 0 LAR, 1 LSL, 2 VERR, 3 VERW): may the selector be used? (core 1's rules)
wire        lar_priv = (xd_dpl >= cpl) && (xd_dpl >= x_sel[1:0]);
wire        lar_conf = x_desc[44] && xd_code && xd_conf;
wire [3:0]  lar_t    = x_desc[43:40];
wire        lar_ok   = x_fn[1:0] == 2'd0 ? ((x_desc[44] || lar_t == 4'h1 || lar_t == 4'h2 || lar_t == 4'h3 || lar_t == 4'h4 || lar_t == 4'h5 ||
                                             lar_t == 4'h9 || lar_t == 4'hB || lar_t == 4'hC) && (lar_conf || lar_priv)) :
                       x_fn[1:0] == 2'd1 ? ((x_desc[44] || lar_t == 4'h1 || lar_t == 4'h2 || lar_t == 4'h3 || lar_t == 4'h9 || lar_t == 4'hB) && (lar_conf || lar_priv)) :
                       x_fn[1:0] == 2'd2 ? (x_desc[44] && (~xd_code || xd_rw) && (lar_conf || lar_priv)) :
                                           (x_desc[44] && ~xd_code && xd_rw && lar_priv);
// X: multiply / divide (multi-cycle; X waits for it)
reg         x_md_run, x_md_fin, x_mcf, x_mde;
reg  [31:0] x_mlo, x_mhi;
wire        md_busy, md_done, md_de, md_cf_of;
wire [31:0] md_lo, md_hi;
wire        x_is_md = x_v && (x_cls == C_MD || x_cls == C_AAM);
wire        md_go   = x_is_md && ~x_md_run && ~x_md_fin && ~md_busy && ~x_ldw;   // (C7c: not before a late load's data is in -
                                                                              //  MUL / DIV [m] took a stale operand on C3r4)
cpu_muldiv md(.clk(clk), .rst_n(rst_n), .start(md_go), .op(x_cls == C_AAM ? 2'd2 : x_fn == 5'd4 ? 2'd0 : x_fn == 5'd5 ? 2'd1 : x_fn[1:0]),
              .sz(x_sz), .a(x_a), .ahi(x_c), .b(x_b), .busy(md_busy), .done(md_done), .de(md_de), .lo(md_lo), .hi(md_hi), .cf_of(md_cf_of));
function cond(input [3:0] c, input [5:0] f);            // (f = OF SF ZF AF PF CF)
    reg v;
    begin
        case(c[3:1])
            3'd0: v = f[5]; 3'd1: v = f[0]; 3'd2: v = f[3]; 3'd3: v = f[0] | f[3];
            3'd4: v = f[4]; 3'd5: v = f[1]; 3'd6: v = f[4] ^ f[5]; default: v = (f[4] ^ f[5]) | f[3];
        endcase
        cond = v ^ c[0];
    end
endfunction

wire [31:0] a_nb = nbytes(a_msz), w_nb = nbytes(w_msz), x_nb = nbytes(x_sz);
always @(*) begin
    rd_addr = esc_rd ? esc_lin : a_lin_ok ? a_lin : a_lin_c; rd_len = esc_rd ? (fd_wm[esc_k] ? 4'd2 : 4'd4) : (a_cls == C_DLD || a_cls == C_GLD) ? 4'd8 : a_nb[3:0]; rd_rmw = a_mem == M_RMW && ~esc_rd; rd_sys = a_sys && ~esc_rd;
    wr_addr = esc_wr ? esc_lin : sb_v ? sb_lin : w_lin; wr_data = esc_wr ? esc_wdata : sb_v ? sb_sd : w_sd;
    wr_len = esc_wr ? esc_wlen : sb_v ? sb_len : w_nb[2:0]; wr_sys = w_sys && ~esc_wr && ~sb_v;
    // port I/O has side effects: only when the instruction is the oldest in the pipe (W empty, no flush pending) -
    // with W merely 'ready', an IN / OUT behind a mispredicted branch, a REP end or a fault reached the hardware
    // (IDE left busy, stray bytes in its command register; DAC index shifted: wrong colours)
    io_wr_c = x_v && x_cls == C_OUT && ~w_v && ~sb_v && ~flush && ~x_ldw;     // (C7c: OUTS - not before its data is in)
    io_rd_c = x_v && x_cls == C_IN && ~w_v && ~sb_v && ~flush && ~x_ldw;
    io_port = x_b[15:0];
    io_len  = x_nb[2:0];
    io_wdata = x_a;
end

//==============================================================================
// the pipeline
//==============================================================================
integer i;
reg [191:0] q_mid;
reg [5:0]   qn_mid;
task wreg(input [3:0] n, input [1:0] sz, input [31:0] v);
    begin
        if(n[3]) t[n[2:0]] <= v;
        else if(sz == SZ8) begin if(n[2]) r[n[1:0]][15:8] <= v[7:0]; else r[n[2:0]][7:0] <= v[7:0]; end
        else if(sz == SZ16) r[n[2:0]][15:0] <= v[15:0];
        else r[n[2:0]] <= v;
    end
endtask
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        for(i = 0; i < 8; i = i + 1) r[i] <= 32'd0; q_rdy_r <= 1'b0; qf_r <= 1'b0; a_rdiss <= 1'b0; x_ldw <= 1'b0; x_lda <= 1'b0; x_ldb <= 1'b0; w_invd <= 1'b0; invl_rq <= 1'b0; ras_sp <= 3'd0; ras_n <= 4'd0; d_rp <= 1'b0; w_wdone <= 1'b0; w_pmatch <= 1'b1; a_jr <= 1'b0; x_jr <= 1'b0; w_jr <= 1'b0; r[2] <= 32'h00000480;    // EDX: the 486 signature (486DX4: family 4 model 8 - a 486 with an FPU and CPUID; was 045Bh = 486SX2)
        for(i = 0; i < 8; i = i + 1) t[i] <= 32'd0;
        for(i = 0; i < 6; i = i + 1) begin sel[i] <= 16'd0; sd[i] <= 64'h0000_9300_0000_FFFF; end
        sel[CS] <= 16'hF000; sd[CS] <= 64'hFF009BFF0000FFFF;
        eip <= 32'h0000FFF0; pf_eip <= 32'h0000FFF0; smc_pend <= 1'b0; ss_pend <= 1'b0; d_lfirst <= 1'b0; d_sh <= 1'b0; dr_n <= 2'd0; dr_bad0 <= 1'b0; dr_bad1 <= 1'b0; d_eip <= 32'h0000FFF0; q_bs <= 32'h0000FFF0; q_pl <= 5'd0; q_tk <= 1'b0; d_ready <= 1'b0; n_v <= 1'b0; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0;
        { f_cf, f_pf, f_af, f_zf, f_sf, f_tf, f_if, f_df, f_of, f_nt, f_rf, f_vm, f_ac, f_id } <= 14'd0; f_iopl <= 2'd0;
        { cr0_pe, cr0_pg, cr0_wp, cr0_am, cr0_cd, cr0_nw, cr0_mp, cr0_em, cr0_ts, cr0_ne } <= 10'd0; cr2 <= 32'd0; cr3 <= 32'd0;
        dr0 <= 32'd0; dr1 <= 32'd0; dr2 <= 32'd0; dr3 <= 32'd0; dr6 <= 32'hFFFF0FF0; dr7 <= 32'h00000400;
        halted <= 1'b0; stopped <= 1'b0; rt <= 1'b0; pr_reset <= 1'b0; flush <= 1'b0; tlbflushall_do <= 1'b0;
        q <= 192'd0; qn <= 7'd0; consume <= 5'd0;
        a_v <= 1'b0; x_v <= 1'b0; w_v <= 1'b0; a_lin_ok <= 1'b0; a_ld_ok <= 1'b0; w_ldw <= 1'b0;
        x_md_run <= 1'b0; x_md_fin <= 1'b0; w_efl <= 1'b0; w_wr2 <= 1'b0; w_fault <= 1'b0;
        ev_pend <= 1'b0; ev_vec <= 8'd0; ev_ret <= 32'd0; int_shadow <= 1'b0; int_ack <= 1'b0;
        ev_err <= 16'd0; ev_haserr <= 1'b0; ev_soft <= 1'b0; ev_g32 <= 1'b0; ev_igate <= 1'b0; ev_dlv <= 1'b0; ev_df <= 1'b0; qfault <= 4'd0;
        ev_inner <= 1'b0; ev_ts <= 1'b0; ev_tsc <= 1'b0; ev_tsrc <= 2'd0; w_tsgo <= 1'b0; ev_ncpl <= 2'd0; ev_vm <= 1'b0; far_gate <= 1'b0; cg32 <= 1'b0; cgcnt <= 5'd0; oss_base <= 32'd0; oss32 <= 1'b0;
        mem_wr_reset <= 1'b0; a_pf <= 1'b0;
        esc_st <= 2'd0; esc_k <= 5'd0; esc_off <= 32'd0; esc_lin <= 32'd0; esc_wbusy <= 1'b0; esc_gap <= 1'b0; esc_wdata <= 32'd0; esc_wlen <= 3'd0; fpu_start <= 1'b0; fpu_abort <= 1'b0; fpu_dinv <= 1'b0; fpu_ack <= 1'b0; fpu_din <= 32'd0;
        idtr_base <= 32'd0; idtr_limit <= 16'h03FF; gdtr_base <= 32'd0; gdtr_limit <= 16'hFFFF;
        ldtr_sel <= 16'd0; ldtr_d <= 64'h0000_8200_0000_FFFF; cs_pm <= 1'b0; tr_sel <= 16'd0; tr_d <= 64'h0000_8B00_0000_FFFF;
    end
    else begin
        rt <= 1'b0; pr_reset <= 1'b0; flush <= 1'b0; tlbflushall_do <= 1'b0; mem_wr_reset <= 1'b0;

        //------------------------------------------------------------ queue
        // q_rdy_r: the decoder saw a complete instruction at a head that is still there next cycle (not taken
        // now, no shift by consume pending)
        q_rdy_r <= ~(pr_reset || flush) && q_ready && ~d1_go && consume == 5'd0;
        if(pr_reset || flush) begin q <= 192'd0; qn <= 7'd0; consume <= 5'd0; qfault <= 4'd0; end
        else begin
            if(~pf_empty && pf_cnt >= 4'd9) qfault <= pf_cnt;
            q_mid  = (q >> { consume[3:0], 3'b000 }) | (pf_take ? ({ 128'd0, pf_dm } << { qn[4:0] - { 1'b0, consume[3:0] }, 3'b000 }) : 192'd0);
            qn_mid = qn - { 1'b0, consume } + (pf_take ? { 2'd0, pf_app } : 6'd0);
            // (D1 takes an instruction with a known fast length: its bytes leave now; consume is 0 then)
            q  <= d1_fast ? q_mid >> { fl_len, 3'b000 } : q_mid;
            qn <= qn_mid - (d1_fast ? { 2'd0, fl_len } : 6'd0);
            consume <= 5'd0;
        end

        //------------------------------------------------------------ W: x87 ESC / FWAIT
        fpu_start <= 1'b0; fpu_abort <= 1'b0; fpu_dinv <= 1'b0; fpu_ack <= 1'b0; esc_gap <= 1'b0;
        if(w_esc && w_fn == 5'd0 && ~flush) begin
            if(esc_rpf || esc_wpf) begin
                fpu_abort <= 1'b1; esc_st <= 2'd0; esc_wbusy <= 1'b0;
                flush <= 1'b1; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0;
                ev_pend <= 1'b1; ev_ts <= 1'b0; ev_inner <= 1'b0; ev_vm <= f_vm; ev_ret <= w_eip; ev_eip0 <= w_eip;
                ev_soft <= 1'b0; ev_df <= 1'b0; ev_haserr <= 1'b1;
                if(esc_rpf) begin
                    ev_vec <= read_page_fault ? 8'd14 : 8'd17; ev_err <= read_page_fault ? pf_read_err : 16'd0;
                    if(read_page_fault) cr2 <= pf_read_cr2;
                   
                end else begin
                    ev_vec <= write_page_fault ? 8'd14 : 8'd17; ev_err <= write_page_fault ? pf_write_err : 16'd0;
                    if(write_page_fault) cr2 <= pf_write_cr2;
                    mem_wr_reset <= 1'b1;
                end
                // synthesis translate_off
                if($test$plusargs("c2faults")) $display("[core2] x87 piece fault (%s) at %h:%h lin %h", esc_rpf ? "read" : "write", sel[CS], w_eip, esc_lin);
                // synthesis translate_on
            end
            else if(esc_st == 2'd0 && ~esc_nm && ~esc_mf && ~fpu_busy && ~sb_v) begin
                fpu_start <= 1'b1; esc_k <= 5'd0; esc_off <= 32'd0; esc_lin <= w_lin;
                esc_st <= (fd_n != 5'd0 && (fd_load || fd_store) && w_mem != M_LD) ? 2'd1 : 2'd3;
                if(w_mem == M_LD) begin fpu_din <= w_b; fpu_dinv <= 1'b1; end      // (the operand A loaded: with the start)
            end
            else if(esc_rd && read_done) begin
                fpu_din <= fd_wm[esc_k] ? { 16'd0, read_data[15:0] } : read_data[31:0]; fpu_dinv <= 1'b1; esc_gap <= 1'b1;
                esc_k <= esc_k + 5'd1; esc_off <= esc_off + (fd_wm[esc_k] ? 32'd2 : 32'd4); esc_lin <= esc_lin + (fd_wm[esc_k] ? 32'd2 : 32'd4);
                if(esc_k + 5'd1 == fd_n) esc_st <= 2'd3;
            end
            else if(esc_st == 2'd1 && ~fd_load && ~fpu_start && fpu_out_skip && ~esc_wbusy) esc_st <= 2'd3;
            else if(esc_wgo) begin
                esc_wbusy <= 1'b1; esc_wdata <= fpu_dout; esc_wlen <= fpu_out_word ? 3'd2 : 3'd4; fpu_ack <= 1'b1;
            end
            else if(esc_wr && write_done) begin
                esc_wbusy <= 1'b0; esc_k <= esc_k + 5'd1; esc_off <= esc_off + { 29'd0, esc_wlen }; esc_lin <= esc_lin + { 29'd0, esc_wlen };
                if(esc_k + 5'd1 == fd_n) esc_st <= 2'd3;
            end
        end
        if(w_v && w_ready) esc_st <= 2'd0;
        if(esc_done && fd_ax && w_fn == 5'd0) r[0][15:0] <= fpu_ax;
        // (#NM / #MF: no error code, not INT n - clear what the previous event left; a stale ev_haserr after a
        //  #PF pushed its error code under Windows' lazy-FPU #NM, and VMM's IRETD popped it as EIP)
        if((esc_nm || esc_mf) && w_ready) begin ev_pend <= 1'b1; ev_ts <= 1'b0; ev_inner <= 1'b0; ev_vm <= f_vm; ev_vec <= esc_nm ? 8'd7 : 8'd16; ev_ret <= w_eip; flush <= 1'b1; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0;
                                               ev_haserr <= 1'b0; ev_err <= 16'd0; ev_soft <= 1'b0; ev_df <= 1'b0; ev_eip0 <= w_eip; end

        //------------------------------------------------------------ W: commit
        if(w_v && w_ready && (w_fault || w_spf)) begin
            // an exception / INT n: nothing of this micro-op commits; D delivers the event. A fault while
            // delivering one: a contributory or #PF pair -> #DF; during #DF -> shutdown (486 rules)
            flush <= 1'b1; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0; ev_pend <= 1'b1; ev_inner <= 1'b0; if(~w_ev || ev_tsc) ev_vm <= f_vm;
            ev_ts <= w_tsgo; ev_tsc <= 1'b0;
            if(~w_ev && ~w_first) begin                  // (the instruction's earlier micro-ops may have moved ESP / set flags)
                r[4] <= esp_ckpt;
                { f_id, f_ac, f_vm, f_rf, f_nt, f_iopl, f_of, f_df, f_if, f_tf, f_sf, f_zf, f_af, f_pf, f_cf } <=
                    { efl_ckpt[21], efl_ckpt[18:16], efl_ckpt[14:6], efl_ckpt[4], efl_ckpt[2], efl_ckpt[0] };
            end
            if(w_spf) begin cr2 <= pf_write_cr2; mem_wr_reset <= 1'b1; end
            if(w_sirb) r[6] <= si_ckpt;                  // MOVS's store faulted: ESI back to the element's start
            // synthesis translate_off
            if(~w_ev && ~w_ftrap && ~w_tsgo && $test$plusargs("c2faults")) $display("[core2] fault %0d (err %h) at %h:%h, micro-op class %0d (cpl %0d cs_pm %b pe %b desc %h)", f_vec, w_spf ? pf_write_err : w_ferr, sel[CS], w_eip, w_cls, cpl, cs_pm, cr0_pe, w_desc);
            if(w_ev) $display("[core2] fault %0d (err %h) inside the delivery of %0d: micro-op class %0d, lin %h, desc %h", f_vec, w_spf ? pf_write_err : w_ferr, ev_vec, w_cls, w_lin, w_desc);
            // synthesis translate_on
            if(w_tsgo) begin                             // a task switch from JMP / CALL / IRET: its micro-ops run as an event
                ev_tsrc <= w_imm[1:0]; ev_ret <= w_nxt; ev_eip0 <= w_eip; ev_soft <= 1'b1; ev_haserr <= 1'b0; ev_err <= 16'd0; ev_df <= 1'b0;
                // synthesis translate_off
                if($test$plusargs("c2faults")) $display("[core2] task switch (%0d) at %h:%h", w_imm[1:0], sel[CS], w_eip);
                // synthesis translate_on
            end
            else if(w_ev && ev_df) begin
                stopped <= 1'b1;
                // synthesis translate_off
                $display("[core2] triple fault at %h:%h", sel[CS], w_eip);
                // synthesis translate_on
            end
            else if(w_ev && ~ev_soft && ((contrib(ev_vec) && contrib(f_vec)) || (ev_vec == 8'd14 && (contrib(f_vec) || f_vec == 8'd14)))) begin
                ev_vec <= 8'd8; ev_err <= 16'd0; ev_haserr <= 1'b1; ev_df <= 1'b1; ev_soft <= 1'b0;
            end
            else begin
                ev_vec <= f_vec; ev_err <= w_spf ? pf_write_err : w_ferr; ev_haserr <= haserr(f_vec) && ~w_ftrap;
                ev_ret <= w_ev ? (ev_soft ? ev_eip0 : ev_ret) : w_ftrap ? w_nxt : w_eip; ev_soft <= w_ftrap; ev_df <= 1'b0;
                if(~w_ev) ev_eip0 <= w_eip;
                if(w_fvec == 8'd14 && ~w_spf) cr2 <= w_fcr2;
            end
        end
        else if(w_v && w_ready && ~esc_nm && ~esc_mf) begin
            if(w_cls == C_GATE) begin ev_g32 <= w_b[3]; ev_igate <= ~w_b[0];
                if(w_b[3:0] == 4'h5) begin ev_ts <= 1'b1; ev_tsrc <= 2'd3; ev_tsc <= 1'b0; d_k <= 7'd0; end   // a task gate
            end
            if(w_cls == C_TSS) case(w_fn[2:0])
                3'd2: begin tr_sel <= w_res[15:0]; tr_d <= w_desc | 64'h0000020000000000; cr0_ts <= 1'b1;   // the switch commits:
                            ev_tsc <= 1'b1; ev_soft <= 1'b1; ev_df <= 1'b0; ev_eip0 <= w_tgt; end         //  faults now at the new EIP
                3'd3: if(cr0_pg) begin cr3 <= w_b; tlbflushall_do <= 1'b1; end
                3'd4: begin ldtr_sel <= w_res[15:0]; ldtr_d <= w_desc; end
                default: ;
            endcase
            // synthesis translate_off
            if(w_ev && $test$plusargs("c2ev")) $display("[core2] ev uop cls %0d: lin %h store %b data %h  res %h -> r%0d (wr %b)  ESP %h SS %h", w_cls, w_lin, w_store, w_sd, w_res, w_rd, w_wr, r[4], sel[SS]);
            // synthesis translate_on
            if(w_cls == C_CGATE) begin far_gate <= 1'b1; cg32 <= w_b[0]; cgcnt <= w_b[5:1]; end
            if(w_cls == C_CCHK) far_gate <= 1'b0;
            if(w_cls == C_SEGW && w_cplov && w_fn[2:0] == SS) begin oss_base <= dbase(sd[SS]); oss32 <= sd[SS][54]; end
            if(w_cls == C_GCHK) begin ev_inner <= w_b[2]; ev_ncpl <= w_b[1:0];
                // synthesis translate_off
                if($test$plusargs("c2faults")) $display("[core2] event %0d: target CS check: inner %b ncpl %0d (cpl %0d)", ev_vec, w_b[2], w_b[1:0], cpl);
                // synthesis translate_on
            end
            if(w_first) begin esp_ckpt <= r[4]; efl_ckpt <= eflags; end
            if(w_ssn) ss_pend <= 1'b1;                   // single-step: TF at the start
            if(w_cls == C_MOV && w_wr2 && w_rd2 == 4'd6 && w_mem == M_LD) si_ckpt <= r[6];
            if(w_wr2) wreg(w_rd2, w_sz2, w_res2);          // (port 1 after port 2: it wins on the same register)
            if(w_wr) wreg(w_rd, w_sz, w_res);
            { f_id, f_ac, f_vm, f_rf, f_nt, f_iopl, f_of, f_df, f_if, f_tf, f_sf, f_zf, f_af, f_pf, f_cf } <=
                { w_efl_new[21], w_efl_new[18:16], w_efl_new[14:6], w_efl_new[4], w_efl_new[2], w_efl_new[0] };
            if(w_cls == C_JMPF || w_cls == C_JMPFR) begin sel[CS] <= w_b[15:0]; sd[CS] <= f_vm ? v86seg(w_b[15:0]) : realseg(sd[CS], w_b[15:0]); cs_pm <= cr0_pe; end
            // interrupt shadow: STI with IF = 0, MOV / POP SS - until the next instruction retires
            if(w_shset) int_shadow <= 1'b1;
            else if(w_last) int_shadow <= 1'b0;
            if(w_cls == C_MOVS) begin sel[w_fn[2:0]] <= w_res[15:0]; sd[w_fn[2:0]] <= f_vm ? v86seg(w_res[15:0]) : realseg(sd[w_fn[2:0]], w_res[15:0]); end
            if(w_cls == C_SEGW) begin
                sel[w_fn[2:0]] <= (w_fn[2:0] == CS && ~w_ret) ? { w_res[15:2], w_cplov ? w_imm[1:0] : (w_ev && ev_inner) ? ev_ncpl : cpl } : w_res[15:0];
                sd[w_fn[2:0]] <= w_desc;
                if(w_fn[2:0] == CS) cs_pm <= 1'b1;
            end
            if(w_cls == C_RSEG) begin sel[w_fn[2:0]] <= w_res[15:0]; if(~w_fn[4]) sd[w_fn[2:0]] <= v86seg(w_res[15:0]); end   // (fn 16: selector only)
            if(w_cls == C_SEGNULL) begin                // outer return: data segments the new CPL may not use become null
                for(i = 0; i < 6; i = i + 1)
                    if((i == ES || i == DS || i == FS || i == GS) && (w_fn[0] || (sd[i][44] && (~sd[i][43] || ~sd[i][42]) && sd[i][46:45] < w_imm[1:0]))) begin
                        sel[i] <= 16'd0; sd[i] <= 64'd0;
                    end
            end
            if(w_cls == C_SYSW) case(w_fn[2:0])
                3'd2: begin ldtr_sel <= w_res[15:0]; ldtr_d <= w_desc; end
                3'd3: begin tr_sel <= w_res[15:0]; tr_d <= w_desc | 64'h0000020000000000; end
                default: begin cr0_pe <= cr0_pe | w_b[0]; cr0_mp <= w_b[1]; cr0_em <= w_b[2]; cr0_ts <= w_b[3]; end   // LMSW
            endcase
            if(w_cls == C_LGDT) begin
                if(w_fn[0]) begin idtr_limit <= w_res[15:0]; idtr_base <= w_sz == SZ16 ? { 8'd0, w_b[23:0] } : w_b; end
                else        begin gdtr_limit <= w_res[15:0]; gdtr_base <= w_sz == SZ16 ? { 8'd0, w_b[23:0] } : w_b; end
            end
            if(w_cls == C_HLT) halted <= 1'b1;
            if(w_cls == C_WRCR && (w_fn[4:0] == 5'd0 || w_fn[4:0] == 5'd3)) tlbflushall_do <= 1'b1;
            if(w_cls == C_WRCR && w_fn[4]) case(w_fn[2:0])
                3'd0: dr0 <= w_b; 3'd1: dr1 <= w_b; 3'd2: dr2 <= w_b; 3'd3: dr3 <= w_b;
                3'd4, 3'd6: dr6 <= w_b | 32'hFFFF0FF0;
                default: dr7 <= w_b | 32'h00000400;
            endcase
            if(w_cls == C_WRCR && ~w_fn[4]) case(w_fn[3:0])
                4'd0: { cr0_pg, cr0_cd, cr0_nw, cr0_am, cr0_wp, cr0_ne, cr0_ts, cr0_em, cr0_mp, cr0_pe } <=
                      { w_b[31], w_b[30], w_b[29], w_b[18], w_b[16], w_b[5], w_b[3], w_b[2], w_b[1], w_b[0] };
                4'd2: cr2 <= w_b;
                4'd3: cr3 <= w_b;
                4'd8: cr0_ts <= 1'b0;                       // CLTS
                default: ;
            endcase
            if(w_cls == C_BAD) begin
                stopped <= 1'b1;
                // synthesis translate_off
                $display("[core2] unimplemented instruction at %h:%h", sel[CS], w_eip);
                // synthesis translate_on
            end
            if(w_last || (w_cls == C_REPCK && w_taken)) begin
                eip <= w_taken ? w_tgt : w_nxt; pf_eip <= w_taken ? w_tgt : w_nxt;
                rt  <= w_cls != C_BAD && ~(w_cls == C_REPEND && w_taken) &&  // (a REP element: not retired)
                       ~(w_ssn && ~w_shset);    // (followed at once by #DB: one record with its delivery, as QEMU)
            end
            if(w_tflush) begin pr_reset <= 1'b1; flush <= 1'b1; q_bs <= w_tgt; q_pl <= 5'd0; q_tk <= 1'b0; pf_eip <= (w_last || w_cls == C_REPCK) ? w_tgt : eip; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0; end
            // a store into code already fetched (the queue, D..X): refetch after this instruction
            else if(w_smcr || w_mis) begin
                pr_reset <= 1'b1; flush <= 1'b1; q_bs <= w_nxt; q_pl <= 5'd0; q_tk <= 1'b0; pf_eip <= w_nxt; d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0;
            end
            if(w_smc_hit && ~w_last && ~w_tflush) smc_pend <= 1'b1;
            if(w_last || w_tflush) smc_pend <= 1'b0;
        end

        if(md_go) x_md_run <= 1'b1;
        if(x_md_run && (md_done || md_de)) begin x_md_fin <= 1'b1; x_mlo <= md_lo; x_mhi <= md_hi; x_mcf <= md_cf_of; x_mde <= md_de; end
        if(x_adv || w_redir || flush) begin x_md_run <= 1'b0; x_md_fin <= 1'b0; end

        //------------------------------------------------------------ X -> W
        w_invd <= w_v && w_cls == C_INVLPG && (w_invd || invl_done) && ~w_ready;
        invl_rq <= w_v && w_cls == C_INVLPG && ~w_invd && ~invl_done && ~w_ready && ~sb_v;
        w_wdone <= w_store && (w_wdone || (write_done && ~sb_v)) && ~w_ready && ~flush;
        // (C13) W's load data / fault arriving while it waits
        if(w_v && w_ldw && read_done) begin w_res <= msk(read_data[31:0], w_msz); w_sd <= msk(read_data[31:0], w_msz); w_ldw <= 1'b0; end
        if(w_v && w_ldw && (read_page_fault || read_ac_fault)) begin
            w_ldw <= 1'b0; w_fault <= 1'b1; w_ftrap <= 1'b0; w_fvec <= read_page_fault ? 8'd14 : 8'd17; w_ferr <= pf_read_err;
            w_fcr2 <= pf_read_cr2; w_taken <= 1'b0;
        end
        if(w_redir || flush) begin w_v <= 1'b0; w_ldw <= 1'b0; w_lovl <= 1'b0; end
        else if(x_adv) begin
            w_lovl <= x_lovl || p_lovset;
            w_v <= 1'b1; w_last <= x_last; w_wr <= x_wr; w_fw <= x_fw; w_cls <= x_cls; w_fn <= x_fn; w_sz <= x_sz; w_msz <= x_msz;
            w_mem <= x_mem; w_rd <= x_rd; w_eip <= x_eip; w_nxt <= x_nxt; w_tgt <= x_tgt; w_b <= x_b; w_lin <= x_lin; w_taken <= 1'b0;
            w_pmatch <= (x_cls == C_JMPR || (x_cls == C_POP && x_fn[0])) ? msk(x_b, x_sz) == x_ptgt :
                        (x_cls == C_CALL && x_fn[0]) ? msk(x_b, x_msz) == x_ptgt : 1'b1;   // (static targets: always the predicted one)
            w_jr <= x_jr; w_sirb <= x_sirb;
            w_wr2 <= x_wr2; w_rd2 <= x_rd2; w_sz2 <= x_sz2; w_res2 <= x_a; w_efl <= 1'b0; w_ev <= x_ev;
            w_fault <= 1'b0; w_ftrap <= 1'b0; w_tsgo <= 1'b0; w_fvec <= 8'd0; w_ferr <= 16'd0; w_imm <= x_imm; w_fcr2 <= x_pf_cr2; w_first <= x_first; w_ret <= x_ret; w_cplov <= x_cplov; w_sys <= x_sys; w_pred <= x_pred; w_ind <= x_ind; w_ipf <= x_ipf; w_ipw <= x_ipw;
            w_flags <= alu_f; w_fmask <= 7'd0; w_res <= x_b; w_sd <= x_b;
            case(x_cls)
                C_ALU:  begin w_res <= alu_r; w_sd <= alu_r; w_flags <= alu_f; w_fmask <= alu_m; end
                C_LEA:  w_res <= x_a;
                C_EXT:  w_res <= x_fn[0] ? ((x_sz == SZ32 ? x_a[31] : x_a[15]) ? 32'hFFFFFFFF : 32'd0)
                                         : (x_sz == SZ32 ? { {16{x_a[15]}}, x_a[15:0] } : { 16'd0, {8{x_a[7]}}, x_a[7:0] });
                C_XT:   w_res <= x_fn[0] ? (x_fn[1] ? { {16{x_b[15]}}, x_b[15:0] } : { 16'd0, x_b[15:0] })
                                         : (x_fn[1] ? { {24{x_b[7]}},  x_b[7:0] }  : { 24'd0, x_b[7:0] });
                C_SETCC: begin w_res <= { 31'd0, cond(x_fn[3:0], x_fin) }; w_sd <= { 31'd0, cond(x_fn[3:0], x_fin) }; end
                C_ADDNF: w_res <= x_sum;
                C_PUSH: begin w_res <= x_sum; w_sd <= x_fn[1] ? (x_fn[0] ? x_efl : (x_efl & 32'hFFFCFFFF)) : x_b; end
                C_CALL: begin w_res <= x_sum; w_sd <= x_nxt; w_taken <= 1'b1;
                              if(x_fn[0]) w_tgt <= msk(x_b, x_msz); end
                C_JMPR: begin w_taken <= 1'b1; w_tgt <= msk(x_b, x_sz); end
                // HLT stops the CPU at itself: W refetches from the next instruction (a taken "jump" to it), so nothing
                // younger runs before the wake-up. D had already issued past it - an INT 16h behind HLT cleared IF and
                // the CPU then slept with interrupts off for good (the BIOS's logo hold, 23 Nov 2026)
                C_HLT:  begin w_taken <= 1'b1; w_tgt <= x_nxt; end
                C_RDS:  begin w_res <= x_a; w_sd <= x_a; end
                C_IN:   w_res <= io_rdata;
                C_POP:  begin w_res <= x_b; w_res2 <= x_sum;
                              if(x_fn[0]) begin w_taken <= 1'b1; w_tgt <= msk(x_b, x_sz); end end   // (C14: RET)
                C_MOV:  begin
                    if(x_wr2) w_res2 <= x_sum;   // string step
                    // real-mode event: the vector's IVT entry past the IDTR limit -> #GP (a 386+ checks it; LIDT with
                    // limit 0 then INT is a reset: #GP -> #DF -> shutdown, which resets the board)
                    if(x_ev && x_fn == 5'd1 && { 22'd0, x_imm[7:0], 2'b11 } > { 16'd0, idtr_limit }) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                end
                C_LAHF: w_res <= { 24'd0, x_efl[7:0] };
                C_RSEG: begin w_res <= x_b; if(x_fn[3]) begin w_taken <= 1'b1; w_tgt <= x_tgt; end end
                C_BAD: if(~x_ev) begin w_fault <= 1'b1; w_fvec <= 8'd6; end              // #UD
                C_DLD: begin
                    w_res <= x_a; w_res2 <= x_c;
                    if(~x_fn[3] && (x_null ? (x_sg == SS || x_sg == CS) : dout(x_sel))) begin   // (fn[3]: a probe - LAR ...)
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= x_null ? 16'd0 : { x_sel[15:2], 2'b00 };
                    end
                end
                C_SEGW: begin
                    w_res <= { 16'd0, x_sel }; w_desc <= x_desc | 64'h0000010000000000; w_sd <= { 24'd0, x_desc[47:40] | 8'h01 };
                    if(x_null || x_desc[40]) w_mem <= M_NONE;                       // (null, or already accessed: no write)
                    if(x_null) w_desc <= 64'd0;
                    if(x_fn[4:3] == 2'b01) begin                        // task switch (probe-loaded descriptor)
                        if(x_null ? (x_sg == CS || x_sg == SS) : (dout(x_sel) || ts_sbad)) begin
                            w_fault <= 1'b1; w_fvec <= 8'd10; w_ferr <= { x_sel[15:2], 2'b00 }; end
                        else if(~x_null && ~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= x_sg == SS ? 8'd12 : 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    end
                    else if(x_null) ;
                    else if(xseg_bad) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= x_sg == SS ? 8'd12 : 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(x_fn[4] && x_tgt > dlimit(x_desc)) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                    if(x_fn[4]) begin w_taken <= 1'b1; w_tgt <= x_tgt; end
                end
                C_LGDT: begin w_res <= x_a; w_b <= x_b; end
                C_INVLPG: begin w_taken <= 1'b1; w_tgt <= x_nxt; end
                C_GPF: begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                C_IOCHK: begin
                    w_res <= x_sum;
                    if(~x_fn[0] ? (~tss32 || (x_sum + 32'd1) > dlimit(tr_d))
                                : (((x_a & 32'hFFFF) >> x_b[2:0]) & (x_fn[2:1] == SZ8 ? 32'h1 : x_fn[2:1] == SZ16 ? 32'h3 : 32'hF)) != 32'd0) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                end
                C_CCHK: begin                                           // far CALL / JMP to a code segment
                    if(xseg_bad) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(x_tgt > dlimit(x_desc)) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                end
                C_CGATE: begin                                          // a call gate (x_desc), selector x_sel
                    w_res <= { 16'd0, x_desc[31:16] }; w_res2 <= x_desc[43] ? { x_desc[63:48], x_desc[15:0] } : { 16'd0, x_desc[15:0] };
                    w_b <= { 26'd0, x_desc[36:32], x_desc[43] };
                    if(x_desc[44] || x_desc[42:40] != 3'b100 || x_desc[46:45] < cpl || x_desc[46:45] < x_sel[1:0]) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                end
                C_RCHK: begin                                           // a return's CS (before anything changes)
                    if(x_null) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                    else if(~x_desc[44] || ~xd_code || x_sel[1:0] < cpl || (xd_conf ? xd_dpl > x_sel[1:0] : xd_dpl != x_sel[1:0])) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                end
                C_RDSYS: begin w_res <= x_a; w_sd <= x_a; end
                C_TSS: begin                                            // x_desc = T2:T3, x_sel the selector in B
                    w_res <= { 16'd0, x_sel }; w_desc <= x_desc;
                    case(x_fn[2:0])
                        3'd0: if(x_imm[1:0] != 2'd2 && (xd_dpl < cpl || xd_dpl < x_sel[1:0])) begin   // JMP / CALL: DPL >= CPL, RPL
                                  w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                              else if(x_imm[1:0] != 2'd2 && x_desc[43:40] == 4'h5 && ~x_desc[47]) begin   // a task gate not present
                                  w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                              else begin w_fault <= 1'b1; w_tsgo <= 1'b1; w_fvec <= 8'hFF; end   // (start the switch)
                        3'd1: begin                                     // the new TSS (IRET: busy, errors #TS; else available)
                            if(x_sel[2]) begin w_fault <= 1'b1; w_fvec <= 8'd10; w_ferr <= { x_sel[15:2], 2'b00 }; end
                            else if(dout(x_sel) || x_desc[44] || x_desc[42:40] != (ev_tsrc == 2'd2 ? 3'b011 : 3'b001)) begin
                                w_fault <= 1'b1; w_fvec <= ev_tsrc == 2'd2 ? 8'd10 : 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                            else if(~x_desc[43] || ~tss32) begin      // a 16-bit TSS (new or current): not implemented
                                w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                            else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                            else if(dlimit(x_desc) < 32'h67) begin w_fault <= 1'b1; w_fvec <= 8'd10; w_ferr <= { x_sel[15:2], 2'b00 }; end
                        end
                        3'd4: if(x_null) w_desc <= 64'd0;               // LDTR: null = no LDT
                              else if(x_sel[2] || dout(x_sel) || x_desc[44] || x_desc[43:40] != 4'h2 || ~x_desc[47]) begin
                                  w_fault <= 1'b1; w_fvec <= 8'd10; w_ferr <= { x_sel[15:2], 2'b00 }; end
                        default: ;
                    endcase
                end
                C_SYSW: begin
                    w_res <= { 16'd0, x_sel }; w_desc <= x_desc; w_sd <= { 24'd0, x_desc[47:40] | 8'h02 };
                    if(x_fn[2:0] != 3'd3) w_mem <= M_NONE;                  // (only LTR writes: the busy bit)
                    if(x_fn[2:0] == 3'd6) begin w_taken <= 1'b1; w_tgt <= x_nxt; end   // LMSW: refetch after it
                    else if(x_fn[2:0] == 3'd2 && x_null) begin w_desc <= 64'd0; end   // LLDT 0: no LDT
                    else if(x_sel[2] || x_null || dout(x_sel)) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(x_fn[2:0] == 3'd2 ? (x_desc[44] || x_desc[43:40] != 4'h2) : (x_desc[44] || (x_desc[43:40] != 4'h1 && x_desc[43:40] != 4'h9))) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                end
                C_LARX: begin                                           // ZF = usable; LAR / LSL write only then
                    w_fmask <= 6'b001000; w_flags <= { 2'b00, lar_ok, 3'b000 }; w_wr <= x_wr && lar_ok;
                    w_res <= x_fn[0] ? dlimit(x_desc) : (x_desc[63:32] & 32'h00FFFF00);
                end
                C_GLD: begin
                    w_res <= x_a; w_res2 <= x_c;
                    if({ 21'd0, x_imm[7:0], 3'b111 } > { 16'd0, idtr_limit }) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { 5'd0, x_imm[7:0], 3'b010 }; end
                end
                C_GATE: begin                                           // x_desc = the gate
                    w_res <= { 16'd0, x_desc[31:16] };                  // T1: the target selector
                    w_res2 <= x_desc[43] ? { x_desc[63:48], x_desc[15:0] } : { 16'd0, x_desc[15:0] };   // T0: the offset
                    w_b <= { 28'd0, x_desc[43:40] };
                    if(x_desc[44] || (x_desc[42:40] != 3'b110 && x_desc[42:40] != 3'b111 && x_desc[43:40] != 4'h5) ||
                       (ev_soft && x_desc[46:45] < cpl)) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { 5'd0, x_imm[7:0], 3'b010 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { 5'd0, x_imm[7:0], 3'b010 }; end
                end
                C_GCHK: begin                                           // the target CS of an interrupt / call gate (fn[0]; fn[1] CALL)
                    if(x_null) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= 16'd0; end
                    else if(~x_desc[44] || ~xd_code || xd_dpl > cpl || (x_fn[0] && ~x_fn[1] && ~xd_conf && xd_dpl != cpl)) begin
                        w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    else if(~x_desc[47]) begin w_fault <= 1'b1; w_fvec <= 8'd11; w_ferr <= { x_sel[15:2], 2'b00 }; end
                    w_b <= { 29'd0, ~xd_conf && xd_dpl < cpl, xd_dpl };   // inner level, its CPL
                    if(~x_fn[0] && ev_vm && xd_dpl != 2'd0) begin w_fault <= 1'b1; w_fvec <= 8'd13; w_ferr <= { x_sel[15:2], 2'b00 }; end
                end
                C_SALC: w_res <= x_fin[0] ? 32'hFF : 32'd0;
                C_RDCR: w_res <= x_fn[4] ? (x_fn[2:0] == 3'd0 ? dr0 : x_fn[2:0] == 3'd1 ? dr1 : x_fn[2:0] == 3'd2 ? dr2 : x_fn[2:0] == 3'd3 ? dr3 :
                                            x_fn[2:1] == 2'b11 ? (x_fn[0] ? dr7 : dr6) : (x_fn[0] ? dr7 : dr6))     // (DR4 / DR5 alias DR6 / DR7)
                               : x_fn[2:0] == 3'd0 ? cr0 : x_fn[2:0] == 3'd2 ? cr2 : x_fn[2:0] == 3'd3 ? cr3 : 32'd0;
                C_WRCR: begin w_taken <= 1'b1; w_tgt <= x_nxt; end     // (refetch after it: CR0 / CR3 change translation; a read right after sees it)
                C_JMPFR: begin w_taken <= 1'b1; w_tgt <= msk(x_a, x_sz); end
                C_CPUID: case(x_fn[1:0])                    // GenuineIntel, family 4 model 5 stepping B (as core 1)
                    2'd0: w_res <= x_a == 32'd0 ? 32'h756E6547 : 32'd0;                     // EBX
                    2'd1: w_res <= x_a == 32'd0 ? 32'h6C65746E : 32'd0;                     // ECX
                    2'd2: w_res <= x_a == 32'd0 ? 32'h49656E69 : { 31'd0, HAS_FPU };        // EDX
                    default: w_res <= x_a == 32'd0 ? 32'd1 : 32'h00000480;                  // EAX (family 4 model 8 stepping 0: 486DX4)
                endcase
                C_INTO: if(x_fn[0] == 1'b0 || x_fin[5]) begin w_fault <= 1'b1; w_ftrap <= 1'b1; w_fvec <= x_imm[7:0]; end
                C_SADV: w_res <= x_sum;
                C_REPCK: begin w_taken <= msk(x_a, x_sz) == 32'd0; w_tgt <= x_nxt; end
                C_REPEND: begin w_res <= x_sum;     // (C10: fn 4, a dword run of REP MOVSB)
                                w_taken <= (msk(x_sum, x_sz) != 32'd0) && (x_fn[1:0] == 2'd0 || (x_fn[1:0] == 2'd1) == x_fin[3]); end
                C_WRF:  begin w_res <= x_a; w_efl <= 1'b1; end
                C_LOOP: begin w_res <= x_sum;
                              w_taken <= x_fn[1:0] == 2'd3 ? msk(x_a, x_sz) == 32'd0
                                       : (msk(x_sum, x_sz) != 32'd0) && (x_fn[1] || (x_fn[0] == x_fin[3])); end
                C_CMPX: begin w_res <= x_fin[3] ? x_b : x_a; w_sd <= x_fin[3] ? x_b : x_a; w_res2 <= x_a; w_wr2 <= x_wr2 && ~x_fin[3]; end
                C_BOUND: if(bound_out) begin w_fault <= 1'b1; w_fvec <= 8'd5; end    // #BR
                C_MD, C_AAM: begin
                    if(x_mde) begin w_fault <= 1'b1; w_fvec <= 8'd0; end     // #DE
                    w_fw <= 1'b1;                            // (w_fmask selects: none for AAD's / AAM's first micro-op)
                    if(x_cls == C_AAM) begin w_res <= { 16'd0, x_mlo[7:0], x_mhi[7:0] }; w_sz <= SZ16; end
                    else if(x_fn[2]) begin w_res <= x_mlo; if(x_fn[0]) begin w_flags <= { x_mcf, 4'd0, x_mcf }; w_fmask <= 6'b100001; end end
                    else if(x_fn[1]) begin                   // DIV / IDIV
                        w_res <= x_sz == SZ8 ? { 16'd0, x_mhi[7:0], x_mlo[7:0] } : x_mlo; w_res2 <= x_mhi;
                        if(x_sz == SZ8) w_sz <= SZ16;
                        w_flags <= 6'b111110; w_fmask <= 6'b111111;
                    end
                    else begin                               // MUL / IMUL
                        w_res <= x_sz == SZ8 ? { 16'd0, x_mhi[7:0], x_mlo[7:0] } : x_mlo; w_res2 <= x_mhi;
                        if(x_sz == SZ8) w_sz <= SZ16;
                        w_flags <= { x_mcf, 4'd0, x_mcf }; w_fmask <= 6'b100001;
                    end
                end
                C_JCC:  w_taken <= cond(x_fn[3:0], x_fin);
                C_JMP, C_JMPF: w_taken <= 1'b1;
                default: ;
            endcase
            if(x_pf && x_cls != C_ESC) begin w_fault <= 1'b1; w_ftrap <= 1'b0; w_fvec <= x_pf_ac ? 8'd17 : 8'd14; w_ferr <= x_pf_err; w_taken <= 1'b0; end
            // (C13) a plain load passing X without its data: it arrives now (w_res), or W waits for it (w_ldw)
            w_ldw <= x_ldpass && ~read_done && ~read_page_fault && ~read_ac_fault;
            if(x_ldpass && read_done) begin w_res <= msk(read_data[31:0], x_msz); w_sd <= msk(read_data[31:0], x_msz); end
            if(x_ldpass && (read_page_fault || read_ac_fault)) begin
                w_fault <= 1'b1; w_ftrap <= 1'b0; w_fvec <= read_page_fault ? 8'd14 : 8'd17; w_ferr <= pf_read_err;
                w_fcr2 <= pf_read_cr2; w_taken <= 1'b0;
            end
            // (#56 phase 4) an x87 operand load that faulted: W reads the operand itself, as before (#NM / #MF first,
            // then the fault with the FPU's abort) - the early load was only a shortcut
            if(x_pf && x_cls == C_ESC) w_mem <= M_NONE;
        end
        else if(w_ready) w_v <= 1'b0;

        //------------------------------------------------------------ A: address, load; A -> X
        if(a_v && a_needs_lin && ~a_lin_ok && ~a_ea_haz) begin a_lin <= a_lin_c; a_lin_ok <= 1'b1; end
        // (#56 phase 4: W's x87 piece read is not the load of an x87 operand waiting in A - a_escw holds that one back)
        // (pipe) A's own result: when no older stage waits for one (they come in order); nothing is held
        if(a_rdiss && a_own && ~esc_rout && read_done) begin a_ld <= (a_cls == C_DLD || a_cls == C_GLD) ? read_data[31:0] : msk(read_data[31:0], a_msz); a_ld_hi <= read_data[63:32]; a_ld_ok <= 1'b1; end
        if(a_take && ~w_redir) a_rdiss <= 1'b1;
        if(a_rdiss && a_own && ~esc_rout && (read_done || read_page_fault || read_ac_fault)) a_rdiss <= 1'b0;
        if(a_adv && a_ldnow) a_rdiss <= 1'b0;                    // (C7b) the read in flight is X's now
        // (C7b) X's late data / fault
        if(x_v && x_ldw && read_done && ~(w_v && w_ldw) && ~w_redir && ~flush) begin
            x_ldw <= 1'b0;
            x_ldd <= msk(read_data[31:0], x_msz);
        end
        if(x_v && x_ldw && (read_page_fault || read_ac_fault) && ~(w_v && w_ldw) && ~w_redir && ~flush) begin
            x_ldw <= 1'b0; x_pf <= 1'b1; x_pf_ac <= ~read_page_fault; x_pf_err <= pf_read_err; x_pf_cr2 <= pf_read_cr2;
        end
        if(a_rdiss && a_own && ~esc_rout && (read_page_fault || read_ac_fault)) begin
            a_pf <= 1'b1; a_pf_ac <= ~read_page_fault; a_pf_err <= pf_read_err; a_pf_cr2 <= pf_read_cr2; a_ld_ok <= 1'b1;
        end
        // (a flushed load still in the pipe: the pipe drops it on p_flush)
        // (C12: these lines stood between the flush and the A -> X move, which became the else of the orphan's fault:
        //  a micro-op leaving A in the cycle an orphan read faulted was lost - with the store buffer, a replayed store)
        if(w_redir || flush) x_lovl <= 1'b0;
        else if(a_adv || x_adv) x_lovl <= 1'b0;
        else if(p_lovset) x_lovl <= 1'b1;
        if(w_redir || flush) begin x_v <= 1'b0; x_ldw <= 1'b0; end
        else if(a_adv) begin
            x_v <= 1'b1; x_last <= a_last; x_wr <= a_wr; x_fw <= a_fw; x_cls <= a_cls; x_fn <= a_fn; x_sz <= a_sz; x_msz <= a_msz;
            x_mem <= a_mem; x_rd <= a_rd; x_eip <= a_eip; x_nxt <= a_nxt; x_tgt <= a_tgt; x_lin <= a_lin_ok ? a_lin : a_lin_c;
            x_wr2 <= a_wr2; x_sirb <= a_sirb; x_rd2 <= a_rd2; x_sz2 <= a_sz2; x_rb <= a_rb; x_imm <= a_imm; x_ev <= a_ev;
            x_first <= a_first; x_ret <= a_ret; x_cplov <= a_cplov; x_sys <= a_sys; x_pred <= a_pred; x_jr <= a_jr; x_ptgt <= a_ptgt; x_ind <= a_ind; x_ipf <= a_ipf; x_ipw <= a_ipw;
            x_pf <= a_pf; x_pf_ac <= a_pf_ac; x_pf_err <= a_pf_err; x_pf_cr2 <= a_pf_cr2;
            // (C7b) a load leaving with its read still in flight: X waits for it; a fault in this very cycle is X's
            // (M2: a completion now is A's only if no older load waits for one in X / W)
            x_ldw <= a_ldnow && ~(a_own && (read_done || read_page_fault || read_ac_fault));
            if(a_ldnow && a_own && (read_page_fault || read_ac_fault)) begin
                x_pf <= 1'b1; x_pf_ac <= ~read_page_fault; x_pf_err <= pf_read_err; x_pf_cr2 <= pf_read_cr2;
            end
            x_c <= a_cls == C_CMPX ? rdreg(4'd0, a_sz) : rdreg(4'd2, a_sz);       // the fixed third operand: EAX / EDX
            x_shc <= a_cnt == 2'd1 ? a_imm[4:0] : a_cnt == 2'd2 ? 5'd1 : a_cnt == 2'd3 ? r[1][4:0] : 5'd0;
            x_ar <= a_cls == C_EXT ? rdsz(ra_raw, ra_h8, a_ra, a_fn[0] ? a_sz : (a_sz == SZ32 ? SZ16 : SZ8)) : rdsz(ra_raw, ra_h8, a_ra, a_sz);
            x_br <= a_immb ? msk(a_imm, a_cls == C_PUSH ? a_msz : a_sz)
                          : rdsz(rb_raw, rb_h8, a_rb, (a_cls == C_OUT || a_cls == C_IN || a_cls == C_IOCHK) ? SZ16 : (a_cls == C_XT || a_cls == C_PUSH || a_cls == C_CALL) ? a_msz : a_sz);
            x_lda <= 1'b0; x_ldb <= 1'b0;
            if(a_ldnow) begin
                x_ldd <= msk(read_data[31:0], a_msz);                   // (on a hit; a later read: x_ldw)
                x_ldb <= a_mem == M_LD; x_lda <= a_mem == M_LDA || a_mem == M_RMW;
            end else begin
                if(a_mem == M_LD) x_br <= a_ldv_lo;
                if(a_mem == M_LDA || a_mem == M_RMW) x_ar <= a_ldv_lo;
            end
            if(a_cls == C_LEA) begin x_ar <= msk(a_off, a_ad32 ? SZ32 : SZ16); x_lda <= 1'b0; end
            if(a_cls == C_JMPFR) begin x_br <= rdsz(rb_raw, rb_h8, a_rb, SZ16); x_ldb <= 1'b0; end
            if(a_cls == C_DLD) begin x_br <= { 16'd0, a_selv }; x_ldb <= 1'b0; x_ar <= a_dskip ? 32'd0 : a_ldv_lo; x_lda <= 1'b0; x_c <= a_dskip ? 32'd0 : a_ldv_hi; end
            if(a_cls == C_LGDT) begin x_br <= t[1]; x_ldb <= 1'b0; end
            if(a_cls == C_RSEG) begin x_br <= rdsz(rb_raw, rb_h8, a_rb, SZ16); x_ldb <= 1'b0; x_tgt <= t[0]; end                                  // (the base: 32 bits; 16-bit LGDT keeps 24 of them)
            if(a_cls == C_RDSYS) begin
                x_ar <= a_fn[3] ? (a_fn[1] ? ((a_fn[0] ? idtr_base : gdtr_base) & (a_sz == SZ32 ? 32'hFFFFFFFF : 32'h00FFFFFF))
                                          : { 16'd0, a_fn[0] ? idtr_limit : gdtr_limit })
                               : a_fn[2] ? cr0 : { 16'd0, a_fn[0] ? tr_sel : ldtr_sel };
            end
            if(a_cls == C_SYSW) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; x_br <= { 16'd0, t[1][15:0] }; x_ldb <= 1'b0; end
            if(a_cls == C_LARX) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; x_br <= { 16'd0, t[1][15:0] }; x_ldb <= 1'b0; end
            if(a_cls == C_CCHK || a_cls == C_CGATE) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; x_br <= { 16'd0, t[1][15:0] }; x_ldb <= 1'b0; x_tgt <= msk(t[0], a_sz); end
            if(a_cls == C_RCHK) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; x_br <= { 16'd0, t[1][15:0] }; x_ldb <= 1'b0; end
            if(a_cls == C_TSS) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; end                         // (B: the selector / CR3)
            if(a_cls == C_GATE || a_cls == C_GCHK) begin x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3]; x_br <= { 16'd0, t[1][15:0] }; x_ldb <= 1'b0; end
            if(a_cls == C_GLD) begin x_ar <= a_ldv_lo; x_lda <= 1'b0; x_c <= a_ldv_hi; end
            if(a_cls == C_SEGW) begin
                x_br <= { 16'd0, a_selv }; x_ldb <= 1'b0; x_ar <= t[2]; x_lda <= 1'b0; x_c <= t[3];
                x_tgt <= a_fn[3] ? msk(t[0], a_sz) : a_tgt;
            end
            if(a_cls == C_ESC) x_tgt <= a_ad32 ? a_off : { 16'd0, a_off[15:0] };       // the FPU's data pointer
            if(a_cls == C_RDS) begin x_ar <= { 16'd0, sel[a_fn[2:0]] }; x_lda <= 1'b0; end
            if(a_cls == C_PUSH && a_fn[0]) begin x_br <= { 16'd0, sel[a_imm[2:0]] }; x_ldb <= 1'b0; end
            if(a_cls == C_IN && a_immb) begin x_br <= a_imm; x_ldb <= 1'b0; end
            if(a_cls == C_MOV && a_wr2) begin x_ar <= a_off; x_lda <= 1'b0; end                                       // string step: the pointer (base + 0)
            if(a_cls == C_POP) begin x_ar <= msk(a_basev, a_sz2); x_lda <= 1'b0; end                                   // ESP at the stack size (forwarded like the address)
            if(a_cls == C_MD && a_fn[2:1] == 2'b01 && a_sz == SZ8) begin x_ar <= rdreg(4'd0, SZ16); x_lda <= 1'b0; end    // 8-bit DIV: AX
            if(a_cls == C_BOUND) x_c <= msk(t[1], a_sz);
            if(a_cls == C_ALU && a_fn >= A_BT && a_fn <= 5'd28) begin                               // bit index modulo the size
                x_br <= (a_immb ? a_imm : rdsz(rb_raw, rb_h8, a_rb, a_sz)) & (a_sz == SZ32 ? 32'd31 : 32'd15); x_ldb <= 1'b0;
            end
            x_fa <= 1'b0; x_fb <= 1'b0;
            x_fah <= hb_a && x_sz == SZ32; x_fas <= a_sz; x_fbh <= hb_b && x_sz == SZ32; x_fbs <= a_rbs;
            if(a_ra_v && ~a_espb && xh_a) x_fa <= 1'b1;                                       // (the producer moves into W now)
            else if(a_ra_v && ~a_espb && wh_a) begin x_ar <= fwv(w_res, hb_a && w_sz == SZ32, a_sz); x_lda <= 1'b0; end // (the producer commits now)
            if(a_espb && a_cls != C_POP) begin x_ar <= a_basev; x_lda <= 1'b0; end                                     // ESP (POP: above, at the stack size)
            if(a_rb_v && xh_b) x_fb <= 1'b1;
            else if(a_rb_v && wh_b) begin x_br <= fwv(w_res, hb_b && w_sz == SZ32, a_rbs); x_ldb <= 1'b0; end
        end
        else if(x_adv) begin x_v <= 1'b0; x_ldw <= 1'b0; end      // (C13: a load passing X leaves no wait behind)
        // X waits while the producer it forwards from commits: keep the value
        if(x_v && ~x_adv && w_v && w_ready) begin
            if(x_fa) begin x_ar <= x_a; x_fa <= 1'b0; x_lda <= 1'b0; end
            if(x_fb) begin x_br <= x_b; x_fb <= 1'b0; x_ldb <= 1'b0; end
        end
        //------------------------------------------------------------ a code fault at the head of the queue
        // (qf_r: the queue head was incomplete last cycle with the fault already in - no bytes come after a fault, so it
        //  still is: the full decoder's ready is not in the path to CR2's enable any more. Timing, C3p1.)
        qf_r <= qfault != 4'd0 && ~q_ready && consume == 5'd0 && ~pr_reset && ~flush;
        if(qf_go && fp_n != 2'd0) begin
            // (C6 BTB) the fault came from a predicted target while the queue waits for the rest of an instruction cut
            // by the prediction: the prediction was wrong - refetch the instruction without it (a real fault recurs)
            pr_reset <= 1'b1; pf_eip <= q_eip; qfault <= 4'd0;
        end
        else if(qf_go) begin
            ev_pend <= 1'b1; ev_ts <= 1'b0; ev_vec <= qfault == 4'd14 ? 8'd14 : 8'd13; ev_ret <= q_eip; ev_soft <= 1'b0; ev_haserr <= 1'b1; ev_inner <= 1'b0; ev_vm <= f_vm; ev_df <= 1'b0;
            // synthesis translate_off
            if($test$plusargs("c2faults")) $display("[core2] code fault %0d at %h:%h (CS desc %h, VM %b)", qfault, sel[CS], q_eip, sd[CS], f_vm);
            // synthesis translate_on
            ev_err <= qfault == 4'd14 ? pf_code_err : 16'd0; if(qfault == 4'd14) cr2 <= pf_code_cr2;
            d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0; pr_reset <= 1'b1; pf_eip <= eip; qfault <= 4'd0; halted <= 1'b0;
        end

        //------------------------------------------------------------ interrupts
        int_ack <= 1'b0;
        if(ss_take) begin ev_pend <= 1'b1; ev_ts <= 1'b0; ev_vec <= 8'd1; ev_ret <= eip; halted <= 1'b0; ev_inner <= 1'b0; ev_vm <= f_vm;
                          ev_soft <= 1'b0; ev_haserr <= 1'b0; ev_err <= 16'd0; ev_df <= 1'b0; ss_pend <= 1'b0; dr6[14] <= 1'b1; end
        else if(int_take) begin ev_pend <= 1'b1; ev_ts <= 1'b0; ev_vec <= interrupt_vector; ev_ret <= eip; int_ack <= 1'b1; halted <= 1'b0; ev_inner <= 1'b0; ev_vm <= f_vm;
                           ev_soft <= 1'b0; ev_haserr <= 1'b0; ev_err <= 16'd0; ev_df <= 1'b0; end

        //------------------------------------------------------------ Jcc / LOOP prediction update (as the branch retires)
        //   (in its own clocked block at the end of the module: written here, inside the async-reset block, the
        //    table became 512 flip-flops + 964 LUTs instead of LUT-RAM - area audit 23 Nov 2026)
        //------------------------------------------------------------ return-address stack (as instructions issue)
        if(d2_done && d_iscall) begin
            ras_sp <= ras_sp + 3'd1;
            if(ras_n != 4'd8) ras_n <= ras_n + 4'd1;
        end
        else if(d2_done && d_isret && ras_n != 4'd0) begin
            ras_sp <= ras_sp - 3'd1;
            ras_n <= ras_n - 4'd1;
        end
        //------------------------------------------------------------ D -> A
        if(w_redir || flush) begin a_v <= 1'b0; a_lin_ok <= 1'b0; a_ld_ok <= 1'b0; a_pf <= 1'b0; d_lfirst <= 1'b0;
            a_rdiss <= 1'b0;                                    // (the pipe drops its load with the flush)
        end
        else if(d_take) begin
            a_v <= 1'b1; a_lin_ok <= 1'b0; a_ld_ok <= 1'b0; a_pf <= 1'b0;
            a_last <= u_last; a_wr <= u_wr; a_fw <= u_fw; a_immb <= u_immb; a_ra_v <= u_ra_v; a_rb_v <= u_rb_v;
            a_cls <= u_cls; a_fn <= u_fn; a_sz <= u_sz; a_msz <= u_msz; a_ra <= u_ra; a_rb <= u_rb; a_rd <= u_rd; a_imm <= u_imm; a_tgt <= u_tgt;
            a_ea_b <= u_ea_b; a_ea_i <= u_ea_i; a_ea_base <= u_ea_base; a_ea_idx <= u_ea_idx; a_ea_sc <= u_ea_sc; a_ad32 <= u_ad32;
            a_mem <= u_mem; a_am <= u_am; a_seg <= u_seg; a_disp <= u_disp;
            a_wr2 <= u_wr2; a_sirb <= u_sirb; a_rd2 <= u_rd2; a_sz2 <= u_sz2; a_cnt <= u_cnt; a_xlat <= u_xlat; a_bto <= u_bto;
            a_eip <= d_eip; a_nxt <= nxt;
            a_ev <= u_ev; a_first <= (d_k == 7'd0 && ~d_sub) || d_lfirst; a_ret <= u_ret; a_cplov <= u_cplov; a_sys <= (u_am == AM_DESC || u_am == AM_LIN) && ~u_usr; a_pred <= d_pred || d_retfuse; a_jr <= d_jpred || d_retjmp || d_ipred || d_retfuse; a_ptgt <= d_retfuse ? ras_top : d_ptgt;
            a_ind <= d_isind && u_last; a_ipf <= d_fp && ~d_fpk[1]; a_ipw <= d_fpw;
            if(~ev_pend && ~d_2b && d_op == 8'hCF && d_k == 7'd3 && pm_now && cpl == 2'd0 && t[4][17]) d_v86r <= 1'b1;
            if(u_last) d_v86r <= 1'b0;
            if(ev_pend) ev_dlv <= 1'b1;
            d_lfirst <= 1'b0;
            if(u_last && ~ev_pend && ~d_split) d_sh <= d_shset;
            if(d_split) d_sub <= 1'b1;
            else if(d_rloop) begin d_k <= 7'd1; d_lfirst <= 1'b1; end      // the next element (its own fault checkpoint)
            else if(u_last) begin
                d_sub <= 1'b0;
                if(ev_pend) begin ev_pend <= 1'b0; ev_dlv <= 1'b0; ev_ts <= 1'b0; ev_tsc <= 1'b0; end else d_ready <= 1'b0;
                d_k <= 7'd0;
            end
            else begin d_k <= d_k + 7'd1; d_sub <= 1'b0; end
        end
        else if(a_adv) begin a_v <= 1'b0; a_lin_ok <= 1'b0; a_ld_ok <= 1'b0; a_pf <= 1'b0; end

        // (C6 BTB) stores into a predicted target's code while the prediction waits in the buffer / D2
        if(fp_wst(n_fpl)) n_fpb <= 1'b1;
        if(fp_wst(d_fpl)) d_fpb <= 1'b1;
        //------------------------------------------------------------ D1 -> buffer -> D2 (after D2's own update: these win)
        // D2 takes the buffered instruction when it finishes its own (or is empty); D1 pushes into D2 when D2 is (being)
        // emptied and the buffer is empty, else into the buffer
        if(w_redir || flush) begin d_ready <= 1'b0; n_v <= 1'b0; end
        else begin
            if(n_v && (~d_ready || d2_done)) begin
                d_ready <= 1'b1; d_eip <= n_eip; d_bctr <= bht[n_eip[7:0]];
                d_fpw <= n_fpw; d_fp <= n_fp; d_fx <= n_fx; d_fpb <= n_fpb || fp_wst(n_fpl); d_fpt <= n_fpt; d_fpl <= n_fpl; d_fpe <= n_fpe[8:0]; d_fpk <= n_fpk;
            d_too_long <= n_too_long;
            d_opsize <= n_opsize;
            d_adsize <= n_adsize;
            d_lock <= n_lock;
            d_rep <= n_rep;
            d_repne <= n_repne;
            d_segv <= n_segv;
            d_2b <= n_2b;
            d_hasmodrm <= n_hasmodrm;
            d_hassib <= n_hassib;
            d_op32 <= n_op32;
            d_ad32 <= n_ad32;
            d_seg <= n_seg;
            d_rf <= n_rf;
            d_rm <= n_rm;
            d_immlen <= n_immlen;
            d_npfx <= n_npfx;
            d_need <= n_need;
            d_op <= n_op;
            d_modrm <= n_modrm;
            d_sib <= n_sib;
            d_mod <= n_mod;
            d_disp <= n_disp;
            d_imm <= n_imm;
            d_imm2 <= n_imm2;
                n_v <= 1'b0;
            end
            if(d1_go) begin
                q_bs <= q_eip; q_pl <= q_need; q_tk <= q_fpm; q_tt <= fh_t; consume <= fl_ok ? 5'd0 : q_need;   // (past a predicted branch: its target)
                if(~n_v && (~d_ready || d2_done)) begin
                    d_ready <= 1'b1; d_eip <= q_eip; d_bctr <= bht[q_eip[7:0]];
                    d_fpw <= fh_w; d_fp <= q_fpm; d_fx <= q_fpx; d_fpb <= fh_b || fp_wst(fh_l); d_fpt <= fh_t; d_fpl <= fh_l; d_fpe <= fh_e[8:0]; d_fpk <= fh_k;
                    d_too_long <= q_too_long;
                    d_opsize <= q_opsize;
                    d_adsize <= q_adsize;
                    d_lock <= q_lock;
                    d_rep <= q_rep;
                    d_repne <= q_repne;
                    d_segv <= q_segv;
                    d_2b <= q_2b;
                    d_hasmodrm <= q_hasmodrm;
                    d_hassib <= q_hassib;
                    d_op32 <= q_op32;
                    d_ad32 <= q_ad32;
                    d_seg <= q_seg;
                    d_rf <= q_rf;
                    d_rm <= q_rm;
                    d_immlen <= q_immlen;
                    d_npfx <= q_npfx;
                    d_need <= q_need;
                    d_op <= q_op;
                    d_modrm <= q_modrm;
                    d_sib <= q_sib;
                    d_mod <= q_mod;
                    d_disp <= q_disp;
                    d_imm <= q_imm;
                    d_imm2 <= q_imm2;
                end
                else begin
                    n_v <= 1'b1; n_eip <= q_eip;
                    n_fpw <= fh_w; n_fp <= q_fpm; n_fx <= q_fpx; n_fpb <= fh_b || fp_wst(fh_l); n_fpt <= fh_t; n_fpl <= fh_l; n_fpe <= fh_e; n_fpk <= fh_k;
                    n_too_long <= q_too_long;
                    n_opsize <= q_opsize;
                    n_adsize <= q_adsize;
                    n_lock <= q_lock;
                    n_rep <= q_rep;
                    n_repne <= q_repne;
                    n_segv <= q_segv;
                    n_2b <= q_2b;
                    n_hasmodrm <= q_hasmodrm;
                    n_hassib <= q_hassib;
                    n_op32 <= q_op32;
                    n_ad32 <= q_ad32;
                    n_seg <= q_seg;
                    n_rf <= q_rf;
                    n_rm <= q_rm;
                    n_immlen <= q_immlen;
                    n_npfx <= q_npfx;
                    n_need <= q_need;
                    n_op <= q_op;
                    n_modrm <= q_modrm;
                    n_sib <= q_sib;
                    n_mod <= q_mod;
                    n_disp <= q_disp;
                    n_imm <= q_imm;
                    n_imm2 <= q_imm2;
                end
            end
        end
        //------------------------------------------------------------ D redirect (wins over D1 / the buffer this cycle)
        if(w_redir || flush) d_rp <= 1'b0;
        else if(d_retearly) begin d_rp <= 1'b1; d_rtgt <= ras_top; end
        else if(d_take && d_retjmp) d_rp <= 1'b0;
        if(w_redir || flush) begin dr_n <= 2'd0; dr_bad0 <= 1'b0; dr_bad1 <= 1'b0; end
        else begin : drq
            reg [1:0] n; reg b0, b1;
            // W commits a store into a redirected target's code: those redirects refetch at W after all
            b0 = dr_bad0 || (w_v && w_ready && w_drhit && dr_n != 2'd0) || (st_r_v && dr_n != 2'd0 && st_r_lin - dr_lin0 < 32'd128);
            b1 = dr_bad1 || (w_v && w_ready && w_drhit && dr_n == 2'd2) || (st_r_v && dr_n == 2'd2 && st_r_lin - dr_lin1 < 32'd128);
            n = dr_n;
            if(w_v && w_ready && w_jr && n != 2'd0) begin           // the oldest redirect retires
                dr_lin0 <= dr_lin1; b0 = b1; b1 = 1'b0; n = n - 2'd1;
            end
            if(d_redir || d_retearly || d_iredir) begin : rd
                reg [31:0] tg, tl;
                tg = d_retearly ? ras_top : d_iredir ? d_fpt : jtgt;
                tl = d_retearly ? dr_l_ras : d_iredir ? dr_l_fpt : dr_l_j;
                if(~d_iredir && (d_retearly ? ~d_rfok : ~d_fpok)) begin         // (C6 / C8 BTB: fetch is already there - no refetch)
                    pr_reset <= 1'b1; pf_eip <= tg; q_bs <= tg; q_pl <= 5'd0; q_tk <= 1'b0; n_v <= 1'b0;
                    if(d_redir || d_retfuse) d_ready <= 1'b0;   // (a two-micro-op RET stays in D2 for its jump micro-op;
                                                                //  C14's one-micro-op RET is done: D stops here like a jump)
                end
                // (a store committing this cycle into the target's code counts already)
                // (a store committing in this cycle: the delayed check st_r_* next cycle - timing)
                if(n == 2'd0) begin dr_lin0 <= tl; b0 = 1'b0; end
                else begin dr_lin1 <= tl; b1 = 1'b0; end
                n = n + 2'd1;
            end
            dr_n <= n; dr_bad0 <= b0; dr_bad1 <= b1;
            // (C6 BTB) a wrong fetch prediction: refetch after the instruction (fpfix) or from its start (fxfix)
            if(d_fpfix) begin
                pr_reset <= 1'b1; pf_eip <= nxt; q_bs <= nxt; q_pl <= 5'd0; q_tk <= 1'b0; n_v <= 1'b0;
                if(d2_done) d_ready <= 1'b0;
            end
            else if(d_fxfix) begin
                pr_reset <= 1'b1; pf_eip <= d_eip; q_bs <= d_eip; q_pl <= 5'd0; q_tk <= 1'b0; n_v <= 1'b0; d_ready <= 1'b0;
            end
        end
        // (C12) the buffered store faulted: run it again from its EIP, unbuffered (last: overrides D's fetch moves)
        if(sb_flt) begin
            eip <= sb_eip; pf_eip <= sb_eip; q_bs <= sb_eip; q_pl <= 5'd0; q_tk <= 1'b0; pr_reset <= 1'b1; flush <= 1'b1;
            d_k <= 7'd0; d_sub <= 1'b0; d_v86r <= 1'b0; n_v <= 1'b0; d_ready <= 1'b0; smc_pend <= 1'b0;
            mem_wr_reset <= 1'b1;
        end
    end
end

// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c2sb")) begin
    if(w_v && w_ready && w_sbok && ~sb_v) $display("[sb] in   eip %h lin %h data %h len %0d", w_eip, w_lin, w_sd, w_nb[2:0]);
    if(sb_done) $display("[sb] done eip %h", sb_eip);
    if(sb_flt)  $display("[sb] FLT  eip %h (pf %b ac %b)", sb_eip, write_page_fault, write_ac_fault);
    if(sb_v && w_v && w_ready && w_fault) $display("[sb] ?? W fault commits with sb_v: W eip %h", w_eip);
end
integer sb_tw = 0;
always @(posedge clk) if(rst_n && $test$plusargs("c2sb")) begin
    if(sb_flt) sb_tw = 30;
    if(sb_tw > 0 && sb_tw <= 30) begin
        $display("[sbt] flt%b fl%b pr%b eip %h pf_eip %h q_eip %h | D%b %h | A%b %h | X%b %h fault%b | W%b %h rdy%b f%b spf%b | sb%b",
                 sb_flt, flush, pr_reset, eip, pf_eip, q_eip, d_ready, d_eip, a_v, a_eip, x_v, x_eip, x_ldw, w_v, w_eip, w_ready, w_fault, w_spf, sb_v);
        sb_tw = sb_tw - 1;
    end
end
// synthesis translate_on
// (C12) the store buffer's entry
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin sb_v <= 1'b0; sb_nobuf <= 1'b0; sb_lin <= 32'd0; sb_sd <= 32'd0; sb_len <= 3'd0; sb_eip <= 32'd0; end
    else begin
        if(sb_done || sb_flt) sb_v <= 1'b0;
`ifdef C12_SB
        if(w_v && w_ready && w_sbok && ~sb_v) begin
            sb_v <= 1'b1; sb_lin <= w_lin; sb_sd <= w_sd; sb_len <= w_nb[2:0]; sb_eip <= w_eip;
        end
`endif
        if(sb_flt) sb_nobuf <= 1'b1;
        else if(w_v && w_ready && w_store) sb_nobuf <= 1'b0;
        sb_v <= 1'b0; sb_nobuf <= 1'b0;     // (#58 step 3: a store is done at the pipe's accept - no store buffer)
    end
end

// C6 BTB: the fetch redirect, the queue tail's EIP, the prediction FIFO, training
always @(posedge clk) begin
    if(!rst_n) begin pr_fr <= 1'b0; f_eip <= 32'h0000FFF0; fp_n <= 2'd0; fp_pop <= 1'b0; fpb0 <= 1'b0; fpb1 <= 1'b0; btb_va <= 64'd0; btb_vb <= 64'd0; btb_lru <= 64'd0; btb_vr <= 64'd0; bt_tr <= 1'b0; bt_iv <= 1'b0; bt_trr <= 1'b0; bt_ivr <= 1'b0; end
    else begin
        pr_fr  <= btb_hit;
        fr_tgt <= btb_tg;
        if(pr_reset || pr_fr) f_eip <= pf_eip_m;
        else if(pf_take) f_eip <= f_eip + { 28'd0, pf_cnt };
        fp_pop <= ~(pr_reset || flush) && d1_go && (q_fpm || q_fpx);
        st_r_v <= w_v && w_ready && w_store; st_r_lin <= w_lin;
        if(pr_reset || flush) begin fp_n <= 2'd0; fpb0 <= 1'b0; fpb1 <= 1'b0; end
        else begin : fpq
            reg [1:0] n; reg b0, b1;
            n = fp_n; b0 = fpb0 || fp_wst(fpl0); b1 = fpb1 || fp_wst(fpl1);
            if(fp_pop && n != 2'd0) begin
                fpe0 <= fpe1; fpk0 <= fpk1; fpt0 <= fpt1; fpl0 <= fpl1; fpw0 <= fpw1; b0 = b1; n = n - 2'd1;
            end
            if(btb_hit) begin : push
                reg [31:0] e;
                e = f_eip + { 28'd0, btb_k };
                if(~code32) e[31:16] = 16'd0;              // (a CALL's return address, at the default operand size)
                if(n == 2'd0) begin fpw0 <= btb_w; fpe0 <= e; fpk0 <= btb_kd; fpt0 <= btb_tg; fpl0 <= dbase(sd[CS]) + btb_tg; b0 = 1'b0; end
                else begin fpw1 <= btb_w; fpe1 <= e; fpk1 <= btb_kd; fpt1 <= btb_tg; fpl1 <= dbase(sd[CS]) + btb_tg; b1 = 1'b0; end
                n = n + 2'd1;
            end
            fp_n <= n; fpb0 <= b0; fpb1 <= b1;
        end
        // training: D2's taken redirect of a direct jump the BTB did not predict (or predicted elsewhere, or as
        // another kind), and (C8) of a RET (its entry's target unused); a wrong prediction drops its entry.
        // (C8, timing) the request is registered (bt_*) and written a cycle later: D2's decision is no longer in the
        // BTB's write paths (C3q7's worst path ended at btb_va). A lookup in between misses the write, as before.
        bt_tr <= 1'b0; bt_iv <= 1'b0; bt_trr <= 1'b0; bt_ivr <= 1'b0;
        if(w_itr) begin : trind                      // (C9) W: an indirect JMP / CALL's real target (always with w_redir:
            reg [31:0] l;                           //  D2's requests below wait for ~w_redir)
            l = w_nxt - 32'd1;
            bt_tr <= 1'b1; bt_i <= l[8:3]; bt_fp <= w_ipf; bt_w <= w_ipw;
            bt_e <= { 1'b1, w_cls == C_CALL, l[20:9], l[2:0], w_tgt };
        end
        else if(BTB_ON && d_redir && (~d_fpok || d_fpk != { 2'b00, d_op == 8'hE8 }) && ~flush && ~w_redir) begin : tr
            reg [31:0] l;
            l = nxt - 32'd1;
            bt_tr <= 1'b1; bt_i <= l[8:3]; bt_fp <= d_fp && ~d_fpk[1]; bt_w <= d_fpw;
            bt_e <= { 1'b0, d_op == 8'hE8, l[20:9], l[2:0], jtgt };
            if(d_fp && d_fpk[1]) bt_ivr <= 1'b1;            // (a RET-way entry for a jump: drop it)
        end
        else if(BTB_ON && ((d_retearly && (~d_rfok || ~d_fpk[1])) || (d_take && d_isret && d_k == 7'd0 && ~d_sub && ~ev_pend && ~d_fp)) &&
                ~flush && ~w_redir) begin : trr       // (also a RET D2 could not redirect itself - two redirects in flight: next time it waits for one)
            reg [31:0] l;
            l = nxt - 32'd1;
            bt_trr <= 1'b1; bt_i <= l[8:3]; bt_w <= d_fpw;
            bt_e <= { 34'd0, l[20:9], l[2:0] };
            if(d_fp && ~d_fpk[1]) bt_iv <= 1'b1;            // (a way-A / B entry for a RET: drop it)
        end
        else if(d_fpfix || d_fxfix) begin : inv
            reg [8:0] l;
            l = d_fpe - 9'd1;
            bt_i <= l[8:3]; bt_w <= d_fpw;
            if(d_fpk[1]) bt_ivr <= 1'b1; else bt_iv <= 1'b1;
        end
        else if(qf_go && fp_n != 2'd0) begin : invq
            reg [8:0] l;
            l = fh_e[8:0] - 9'd1;
            bt_i <= l[8:3]; bt_w <= fh_w;
            if(fh_k[1]) bt_ivr <= 1'b1; else bt_iv <= 1'b1;
        end
        if(bt_tr) begin : trw
            reg wy;                                  // a wrong prediction's own entry, else the set's next victim
            wy = bt_fp ? bt_w : (~btb_va[bt_i] ? 1'b0 : ~btb_vb[bt_i] ? 1'b1 : btb_lru[bt_i]);
            if(wy) begin btbb[bt_i] <= bt_e; btb_vb[bt_i] <= 1'b1; end
            else   begin btba[bt_i] <= bt_e; btb_va[bt_i] <= 1'b1; end
            btb_lru[bt_i] <= ~wy;
        end
        else if(bt_iv) begin
            if(bt_w) btb_vb[bt_i] <= 1'b0; else btb_va[bt_i] <= 1'b0;
        end
        if(bt_trr) begin : trrw                     // (a second RET of the block joins the entry, sorted; a third drops one)
            reg [18:0] c; reg [2:0] o;
            c = btbr[bt_i]; o = bt_e[2:0];
            if(~btb_vr[bt_i] || c[18:7] != bt_e[14:3]) btbr[bt_i] <= { bt_e[14:3], o, 3'd0, 1'b0 };
            else if(o != c[6:4] && ~(c[0] && o == c[3:1])) btbr[bt_i] <= o < c[6:4] ? { bt_e[14:3], o, c[6:4], 1'b1 } : { bt_e[14:3], c[6:4], o, 1'b1 };
            btb_vr[bt_i] <= 1'b1;
        end
        else if(bt_ivr) btb_vr[bt_i] <= 1'b0;
    end
end
// synthesis translate_off
always @(posedge clk) if(rst_n && $test$plusargs("c2btb") && (btb_hit || d_fpfix || d_fxfix || (d_redir && d_fpok) || (d_retearly && d_fp) || (qf_go && fp_n != 2'd0)))
    $display("[core2] BTB %s at %h -> %h", btb_hit ? (btb_kd[2] ? "hitI " : btb_kd[1] ? "hitR " : btb_kd[0] ? "hitC " : "hit  ") : d_fpfix ? "FIX  " : d_fxfix ? "CROSS" :
             (qf_go && fp_n != 2'd0) ? "QFLT " : d_retearly ? (d_rfok ? "okR  " : "badR ") : "ok   ",
             btb_hit ? f_eip : d_eip, btb_hit ? btb_tg : d_fpt);
// synthesis translate_on

// synthesis translate_off
// +c8ret: every RET as D2 starts it - fetch-predicted (fp, kind), redirected by D2 (retearly), the prediction right (rfok)
always @(posedge clk) if(rst_n && $test$plusargs("c8ret") && d_take && d_isret && d_k == 7'd0)
    $display("[c8] %0t RET %h fp %b fpk %b retearly %b rfok %b dr_n %0d ras_n %0d top %h fpt %h", $time, d_eip, d_fp, d_fpk, d_retearly, d_rfok, dr_n, ras_n, ras_top, d_fpt);
// synthesis translate_on
assign code_wait = ~q_rdy_r && ~d_ready && ~n_v && pf_empty && ~a_v && ~x_v && ~w_v;

// synthesis translate_off
// +c2ft: a per-cycle front-end trace (redirects, prefetch, queue, D1, D2, W)
reg c2ft_on; initial c2ft_on = $test$plusargs("c2ft");
always @(posedge clk) if(rst_n && c2ft_on)
    $display("[ft] %0t feip %h pfm %h fr %b pr %b pfe %b take %b cnt %0d qn %0d q_eip %h d1 %b n %b d2 %b take %b redir %b dr_n %0d tg %h | a %b x %b w %b weip %h",
        $time, f_eip, pf_eip_m, pr_fr, pr_reset, pf_empty, pf_take, pf_cnt, qn, q_eip, d1_go, n_v, d_ready, d_take, d_redir, dr_n, jtgt, a_v, x_v, w_v && w_ready, w_eip);
// synthesis translate_on
// synthesis translate_off
always @(posedge clk) if(rst_n && d1_fast && ~q_ready) begin
    $display("[core2] FAST LENGTH READY MISMATCH at %h: op %h fast %0d, the decoder not ready (qn %0d)", q_eip, fl_op, fl_len, qn); $finish;
end
always @(posedge clk) if(rst_n && d1_go && fl_ok && { 1'b0, fl_len } != qd_need) begin
    $display("[core2] FAST LENGTH MISMATCH at %h: op %h fast %0d decoder %0d", q_eip, fl_op, fl_len, qd_need); $finish;
end
// (T59) the fields D1 takes must be the full decoder's for this head: the prefix-free copy's (fl_ok) or the registered
// ones (q_rdy_r)
// (ModR/M and SIB are the bytes after the opcode whether the instruction has them or not - past its end they change
//  as the queue fills: compared only when present)
wire [7:0]  qd_mrm = qd_hasmodrm ? qd_modrm : 8'd0, q_mrm = q_hasmodrm ? q_modrm : 8'd0;
wire [7:0]  qd_sbm = qd_hassib ? qd_sib : 8'd0,     q_sbm = q_hassib ? q_sib : 8'd0;
wire [159:0] qd_all = { qd_too_long, qd_opsize, qd_adsize, qd_lock, qd_rep, qd_repne, qd_segv, qd_seg, qd_npfx, qd_2b, qd_op,
                        qd_hasmodrm, qd_mrm, qd_hassib, qd_sbm, qd_disp, qd_imm, qd_imm2, qd_immlen,
                        qd_op32, qd_ad32, qd_need };
wire [159:0] q_all  = { q_too_long, q_opsize, q_adsize, q_lock, q_rep, q_repne, q_segv, q_seg, q_npfx, q_2b, q_op,
                        q_hasmodrm, q_mrm, q_hassib, q_sbm, q_disp, q_imm, q_imm2, q_immlen,
                        q_op32, q_ad32, q_need };
always @(posedge clk) if(rst_n && d1_go && q_all != qd_all) begin
    $display("[core2] D1 FIELDS MISMATCH at %h: op %h fast %b rdy_r %b\n  taken %h\n  full  %h", q_eip, qd_op, fl_ok, q_rdy_r, q_all, qd_all); $finish;
end
// stall profile (simulation): +c2prof[=N] prints, every N cycles (default 50M), where the cycles went. Each cycle is
// charged to the oldest stage that is blocked: W committing (useful), W waiting (store / ESC / other), X busy
// (I/O, MUL/DIV), A waiting (register hazard, address, load blocked by an older store, load in flight), or nothing
// in A/X/W (front end: refill after a W redirect, D waiting for bytes, D decoding / sequencing)
longint pf_n, pf_every, pf_c[0:15], pf_ins, pf_t, pf_i;
reg     pf_on;
initial begin
    pf_on = $value$plusargs("c2prof=%d", pf_every) || $test$plusargs("c2prof");
    if(pf_every == 0) pf_every = 50000000;
    pf_n = 0; pf_ins = 0; pf_t = 0; for(pf_i = 0; pf_i < 16; pf_i = pf_i + 1) pf_c[pf_i] = 0;
end
always @(posedge clk) if(rst_n && pf_on) begin
    pf_n = pf_n + 1; pf_t = pf_t + 1;
    if(w_v && w_ready && w_last) pf_ins = pf_ins + 1;
    if(halted)                                   pf_c[15] = pf_c[15] + 1;
    else if(w_v && w_ready)                      pf_c[0] = pf_c[0] + 1;   // W commits
    else if(w_v && w_store)                      pf_c[1] = pf_c[1] + 1;   // W: store waiting for write_done
    else if(w_v && w_esc)                        pf_c[2] = pf_c[2] + 1;   // W: x87
    else if(w_v)                                 pf_c[3] = pf_c[3] + 1;   // W: other (INVLPG, redirect waiting for a read)
    else if(x_v)                                 pf_c[4] = pf_c[4] + 1;   // X busy (I/O, MUL/DIV)
    else if(a_v && a_src_haz)                    pf_c[5] = pf_c[5] + 1;   // A: register hazard
    else if(a_v && a_needs_lin && ~a_lin_ok)     pf_c[6] = pf_c[6] + 1;   // A: address / TLB
    else if(a_v && a_needs_ld && ~a_ld_ok && ~a_pf && st_pending) pf_c[7] = pf_c[7] + 1;   // A: load held by a store
    else if(a_v && a_needs_ld && ~a_ld_ok && ~a_pf) pf_c[8] = pf_c[8] + 1;   // A: load in flight
    else if(a_v)                                 pf_c[9] = pf_c[9] + 1;   // A moving to X (pipeline filling)
    else if(flush)                               pf_c[10] = pf_c[10] + 1; // the cycle after a W redirect
    else if(~d_ready && ~n_v)                    pf_c[11] = pf_c[11] + 1; // D: no instruction (fetch / refill)
    else                                         pf_c[12] = pf_c[12] + 1; // D: decoding / sequencing / held
    if(pf_n % pf_every == 0) begin : rep
        longint run;
        run = pf_n - pf_c[15];                   // cycles not halted (per cent of these)
        if(run == 0) run = 1;
        $display("[c2prof] at %0d: %0d run (%0d halted), %0d instr, %0d.%02d cyc/instr | commit %0d | W st %0d x87 %0d oth %0d | X %0d | A haz %0d addr %0d ld-st %0d ld %0d fill %0d | flush %0d D-empty %0d D-busy %0d",
                 pf_t, run, pf_c[15], pf_ins, pf_ins ? run / pf_ins : 0, pf_ins ? (run * 100 / pf_ins) % 100 : 0,
                 pf_c[0]*100/run, pf_c[1]*100/run, pf_c[2]*100/run, pf_c[3]*100/run, pf_c[4]*100/run, pf_c[5]*100/run,
                 pf_c[6]*100/run, pf_c[7]*100/run, pf_c[8]*100/run, pf_c[9]*100/run, pf_c[10]*100/run, pf_c[11]*100/run,
                 pf_c[12]*100/run);
        pf_n = 0; pf_ins = 0; for(pf_i = 0; pf_i < 16; pf_i = pf_i + 1) pf_c[pf_i] = 0;
    end
end
// +c2ld: loads leaving A (C7 a_ldnow check)
always @(posedge clk) if(rst_n && $test$plusargs("c2ld") && a_adv && a_needs_ld)
    $display("[ld] cls %0d now %b ok %b done %b esc %b lo %h hi %h rd %h", a_cls, a_ldnow, a_ld_ok, read_done, esc_rd, a_ldv_lo, a_ldv_hi, read_data);
// (simulation, #58) every read completion goes to the load whose address it served: W's waiting load, else X's, else A's
// (the TLB's linear holds the served address at the done; a line-crossing read's second part is skipped)
reg [31:0] rdchk_lin;
wire [31:0] rdchk_srv = mem.mpipe.s_a;            // (the pipe: the request whose result this is)
always @(posedge clk) if(rst_n && read_done) begin
    rdchk_lin = (w_v && w_ldw) ? w_lin : (x_v && x_ldw) ? x_lin : a_lin_ok ? a_lin : a_lin_c;
    if(((w_v && w_ldw) || (x_v && x_ldw && (x_cls == C_MOV || x_cls == C_POP) && x_mem == M_LD) ||
        (~(x_v && x_ldw) && a_v && a_rdiss && (a_cls == C_MOV || a_cls == C_POP) && a_mem == M_LD)) && mem.rs_state != 2'd2 &&
       rdchk_srv != rdchk_lin && ~(rdchk_srv[3:0] == 4'd0 && rdchk_srv[31:4] == rdchk_lin[31:4] + 28'd1) &&
       ~esc_rd && mem.tlb_inst.cr0_pg == cr0_pg)
        $display("[core2] READ OWNER MISMATCH at %0t: served %h, owner %s lin %h, eip %h", $time, rdchk_srv,
                 (w_v && w_ldw) ? "W" : (x_v && x_ldw) ? "X" : "A", rdchk_lin, eip);
end
// (simulation, #58) +c2rd_from=N +c2rd_to=M: the read ports cycle by cycle (cycles counted from reset)
integer c2rd_cyc = 0, c2rd_from = -1, c2rd_to = -1;
initial begin if (!$value$plusargs("c2rd_from=%d", c2rd_from)) c2rd_from = -1; if (!$value$plusargs("c2rd_to=%d", c2rd_to)) c2rd_to = -1; end
always @(posedge clk) begin
    c2rd_cyc = c2rd_cyc + 1;
    if(c2rd_from >= 0 && c2rd_cyc >= c2rd_from && c2rd_cyc < c2rd_to)
        $display("[rd] %0d eip %h | A%b c%0d lin %h ok%b rdiss%b ear%b ldgo%b | X%b c%0d lin %h ldw%b | W%b c%0d lin %h ldw%b rdy%b | req%b wr%b addr %h acc%b done%b | tlb%0d lin %h rs%0d | flush%b redir%b",
                 c2rd_cyc, eip, a_v, a_cls, a_lin_ok ? a_lin : a_lin_c, a_ld_ok, a_rdiss, a_ldearly, a_ld_go,
                 x_v, x_cls, x_lin, x_ldw, w_v, w_cls, w_lin, w_ldw, w_ready, mp_req, mp_wr, mp_addr, mp_acc, read_done,
                 mem.tlb_inst.state, mem.tlb_inst.linear, mem.rs_state, flush, w_redir);
end
// per-cycle pipeline trace (simulation): +c2cyc
always @(posedge clk) if(rst_n && $test$plusargs("c2cyc"))
    $display("[cyc] q%0d pfe%b pr%b deip %h | D %b%b k%0d | A %b c%0d lin%b ld%b rdo%b rdn%b haz%b%b adv%b | X %b c%0d adv%b | W %b c%0d rdy%b st%b",
             qn, pf_empty, pr_reset, d_eip, d_ready, d_take, d_k, a_v, a_cls, a_lin_ok, a_ld_ok, mp_req, read_done, a_src_haz, a_ea_haz, a_adv,
             x_v, x_cls, x_adv, w_v, w_cls, w_ready, w_store);
always @(posedge clk) if(pr_reset && $test$plusargs("c2pf")) $display("[core2] prefetch restart: eip %h CS %h desc %h VM %b", eip, sel[CS], sd[CS], f_vm);
// stall watchdog (simulation): nothing retired for 10M cycles outside HLT - print the state and stop
integer wd_n = 0;
always @(posedge clk) begin
    if(rt || halted || !rst_n) wd_n <= 0; else wd_n <= wd_n + 1;
    if(wd_n == 10000000) begin
        $display("[core2] WATCHDOG: nothing retired for 10M cycles: eip %h:%h  D %h k %0d  A %b(cls %0d) X %b(cls %0d) W %b(cls %0d)  ev %b int_do %b IF %b shadow %b | A: haz %b/%b lin %b(%b) ld %b(%b) skip %b pf %b stp %b sel %h",
                 sel[CS], eip, d_eip, d_k, a_v, a_cls, x_v, x_cls, w_v, w_cls, ev_pend, interrupt_do, f_if, int_shadow,
                 a_src_haz, a_ea_haz, a_needs_lin, a_lin_ok, a_needs_ld, a_ld_ok, a_dskip, a_pf, st_pending, a_selv);
        $display("[core2] WATCHDOG: reads: x_ldw %b w_ldw %b a_rdiss %b | esc_rd %b a_escw %b ld_st_wait %b",
                 x_ldw, w_ldw, a_rdiss, esc_rd, a_escw, ld_st_wait);
        $finish;
    end
end
// synthesis translate_on

//==============================================================================
// outputs, the retire record
//==============================================================================
wire        rt_valid  = rt;
wire [31:0] rt_eflags = eflags;
assign interrupt_done = int_ack;
assign shutdown       = stopped;
assign dbg_linear_ip  = dbase(sd[CS]) + eip;
assign dbg_if         = f_if;
assign dbg_user       = cpl == 2'd3;
assign dbg_regs       = { r[7], r[6], r[5], r[4], r[3], r[2], r[1], r[0] };
`ifdef DEBUG_SNAP
// debug snapshot record (dbg_snap / tools/board_run.py), kept small (core 2's timing margin is tiny):
// 0-11 trail (W's taken transfers: from offset, to offset, ESP) x 4 newest first; at the freeze entry 0 =
// { faulting EIP offset, EEEEEE:vector, error code }. 36 EFLAGS, 37 CR0, 38 vector, 39 transfers, 40 frozen.
// 65-74 at the freeze: T0 T1 T4 T5 T6 T2 T3 (an IRET / RETF: popped EIP, CS, EFLAGS, ESP, SS; the CS
// descriptor), ECX, EDX, {CS, ESP checkpoint[15:0]}; 75-79 {DS,ES}, {SS,attr}, EAX, EBX, ESP;
// 41-44 EBP ESI EDI, {cpl, delivering-an-event}.
// Freeze: the first fault at ring 0 outside V86 that is not #PF, #NM, #DB (VMM takes none normally).
reg [31:0] dx_from [0:3], dx_to [0:3], dx_sp [0:3];
reg [31:0] dz [0:18];
reg [31:0] dx_cnt; reg dx_frz; reg [7:0] dx_vec;
integer di;
always @(posedge clk) begin
    if(!rst_n) begin
        dx_frz <= 1'b0; dx_cnt <= 32'd0; dx_vec <= 8'd0;
        for(di = 0; di < 4; di = di + 1) begin dx_from[di] <= 32'd0; dx_to[di] <= 32'd0; dx_sp[di] <= 32'd0; end
        for(di = 0; di < 19; di = di + 1) dz[di] <= 32'd0;
    end
    else begin
        if(w_v && w_ready && (w_fault || w_spf) && ~w_ftrap && ~dx_frz && cr0_pe && ~f_vm && cpl == 2'd0 &&
           f_vec < 8'd32 && f_vec != 8'd14 && f_vec != 8'd7 && f_vec != 8'd1) begin
            dx_frz <= 1'b1; dx_vec <= f_vec;
            for(di = 3; di > 0; di = di - 1) begin dx_from[di] <= dx_from[di - 1]; dx_to[di] <= dx_to[di - 1]; dx_sp[di] <= dx_sp[di - 1]; end
            dx_from[0] <= w_eip; dx_to[0] <= { 24'hEEEEEE, f_vec }; dx_sp[0] <= { 16'd0, w_ferr };
            dz[0] <= t[0]; dz[1] <= t[1]; dz[2] <= t[4]; dz[3] <= t[5]; dz[4] <= t[6]; dz[5] <= t[2]; dz[6] <= t[3];
            dz[7] <= r[1]; dz[8] <= r[2]; dz[9] <= { sel[CS], esp_ckpt[15:0] };
            dz[10] <= { sel[DS], sel[ES] }; dz[11] <= { sel[SS], sd[SS][55:40] }; dz[12] <= r[0]; dz[13] <= r[3]; dz[14] <= r[4];
            dz[15] <= r[5]; dz[16] <= r[6]; dz[17] <= r[7]; dz[18] <= { cpl, 29'd0, w_ev };
        end
        else if(w_v && w_ready && ~w_fault && ~w_spf && w_taken && w_last && ~dx_frz) begin
            for(di = 3; di > 0; di = di - 1) begin dx_from[di] <= dx_from[di - 1]; dx_to[di] <= dx_to[di - 1]; dx_sp[di] <= dx_sp[di - 1]; end
            dx_from[0] <= w_eip; dx_to[0] <= w_tgt; dx_sp[0] <= r[4]; dx_cnt <= dx_cnt + 32'd1;
        end
    end
end
assign dbg_extra = { dz[14], dz[13], dz[12], dz[11], dz[10], dz[9], dz[8], dz[7], dz[6], dz[5], dz[4], dz[3], dz[2], dz[1], dz[0],
                     640'd0, dz[18], dz[17], dz[16], dz[15],
                     { 31'd0, dx_frz }, dx_cnt, { 24'd0, dx_vec }, cr0, eflags,
                     768'd0,
                     dx_sp[3], dx_to[3], dx_from[3], dx_sp[2], dx_to[2], dx_from[2],
                     dx_sp[1], dx_to[1], dx_from[1], dx_sp[0], dx_to[0], dx_from[0] };
`elsif TF_LOG
// triple-fault log (pc_soc tf_report prints it on the UART when the core shuts down, before the board
// resets): the last 4 exceptions / INT n committed at W, newest first, 4 dwords each:
//   EIP offset, { CS, error code }, the micro-op's linear address, { vector, event being delivered,
//   flags (bit 7 inside a delivery, 6 V86, 5:4 CPL, 3 PE, 2 trap / INT n, 1 the #DF delivery), 8'h00 }
// then CR2, EFLAGS, CR0, { SS, 16'h0 }, ESP, the count of logged events.
reg [31:0] tl [0:15];
reg [31:0] tl_cnt;
integer ti;
always @(posedge clk) begin
    if(!rst_n) begin tl_cnt <= 32'd0; for(ti = 0; ti < 16; ti = ti + 1) tl[ti] <= 32'd0; end
    else if(w_v && w_ready && (w_fault || w_spf) && ~w_tsgo && ~stopped) begin
        for(ti = 15; ti > 3; ti = ti - 1) tl[ti] <= tl[ti - 4];
        tl[0] <= w_eip; tl[1] <= { sel[CS], w_spf ? pf_write_err : w_ferr }; tl[2] <= w_lin;
        tl[3] <= { f_vec, w_ev ? ev_vec : 8'h00, w_ev, f_vm, cpl, cr0_pe, w_ftrap, ev_df, 1'b0, 8'h00 };
        tl_cnt <= tl_cnt + 32'd1;
    end
end
assign dbg_extra = { 1792'd0, tl_cnt, r[4], { sel[SS], 16'h0000 }, cr0, eflags, cr2,
                     tl[15], tl[14], tl[13], tl[12], tl[11], tl[10], tl[9], tl[8],
                     tl[7], tl[6], tl[5], tl[4], tl[3], tl[2], tl[1], tl[0] };
`else
assign dbg_extra      = 2560'd0;
`endif
assign dbg_ss_base    = dbase(sd[SS]);
assign dbg_cs         = sel[CS];
assign dbg_cr3        = cr3;
assign dbg_cr0_pg     = cr0_pg;
assign fpu_irq13      = fpu_ferr && ~cr0_ne;

// return-address stack entries in LUT-RAM (written outside the async-reset block: 256 flip-flops before)
always @(posedge clk) if(rst_n && d2_done && d_iscall) ras[ras_sp] <= d_op32 ? nxt : { 16'd0, nxt[15:0] };
// synthesis translate_off
always @(posedge clk) if($test$plusargs("c2orph") && a_adv && a_ldnow && ~read_done)
    $display("[ldw] %0t load at %h waits in X", $time, a_eip);
always @(posedge clk) if($test$plusargs("c2orph") && (w_redir || flush) && x_v && x_ldw)
    $display("[orph] %0t X load at %h flushed, read %s", $time, x_eip, read_done ? "done now" : "in flight");
// synthesis translate_on

// Jcc / LOOP prediction update (as the branch retires): the 2-bit counters in LUT-RAM (no reset: initial values)
wire [1:0]  bht_c  = bht[w_eip[7:0]];
wire        bht_we = rst_n && w_v && w_ready && ~w_fault && ~w_spf && (w_cls == C_JCC || w_cls == C_LOOP) &&
                     ((w_taken && bht_c != 2'b11) || (~w_taken && bht_c != 2'b00));
always @(posedge clk) if(bht_we) bht[w_eip[7:0]] <= w_taken ? bht_c + 2'd1 : bht_c - 2'd1;

endmodule
