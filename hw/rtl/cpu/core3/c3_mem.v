// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_mem: core 3's memory unit (docs/CORE3_PIPELINE.md sections 4, 6, 7; build log docs/CORE3_BUILD.md).
// Core 2's cpu_memory joins the TLB check, the dcache check and the dcache write in one cycle (17 logic levels at
// 75 MHz); core 3 has its own unit, with every check registered before anything uses it:
//
//   accept (the core's A2 / M / store-queue port, one request a cycle; `acc` is a function of registers):
//       the dcache set is read (tags + lines of the 4 ways, block RAM); the TLB set is read and compared (LUT RAM,
//       port 1) and the result registered: physical page, "translation good for this access" (`t_ok`), uncached.
//       A store from the store queue is already physical (W translated it); paging off: physical = linear
//   S   (the core's M): tag compare against the registered physical page -> a load's data (aligned, 8 bytes) and
//       `ld_done`; a load whose translation was not good (TLB miss, no permission, a write's Dirty bit clear) is
//       answered at once with `ld_slow` (no data): W walks the page tables for it and restarts it (build step 3);
//       a store's hit way, byte enables and line-placed data are registered (nothing is written yet)
//   R:  a store is written into its way from R's registers (byte enables) and into the write buffer (the bus
//       writes it through); a load that S could not answer (miss, line-crossing, uncached) goes to the slow engine,
//       and the request behind it (in S then) is dropped there and replayed after it - results stay in order
//
// A load in S whose set was read before a store in R / the one before (W2) wrote it takes their bytes (a register
// compare of the set index: the merge is one level on the data). The slow engine (one request at a time; the pipe
// takes nothing meanwhile): line fills (4-dword bursts; the victim way round robin), uncached reads (A0000-BFFFF and
// E0xxxxxx, a page's PCD, CR0.CD on a miss: the dwords needed), line-crossing loads and stores (two parts; a load's
// second part on the next page looks the TLB up there, a store's has its second physical page with it). The dcache
// is write-through with no allocation on a write miss. The bus master writes the write buffer before any read.
//
// Paging (build step 3, memory side):
//   TLB: 128 entries, 32 sets x 4 ways (set = linear[16:12]) in LUT RAM, valid bits in flops; entry { tag
//   linear[31:17], physical page, U (PDE.U & PTE.U), W (PDE.W & PTE.W), D, uncached (PCD or an uncached region) }.
//   Three read ports, each compared and registered before use: port 1 = the pipe's accept cycle (loads; the
//   engine's second-page lookups; the walker's look-up of its page), port 2 = the micro-op entering W (a store's
//   translation and verdict `wl_ok`, registered as it enters W; W's store goes into the queue physical) or, when E
//   holds no store, the code fetch's page.
//   Walker: only for W (the oldest micro-op, the store queue empty): W's request (`wk_req`) waits for the pipe to be
//   empty, then reads the PDE / PTE through the engine (cached), sets PDE.A (when the PDE is present, as QEMU), PTE.A
//   and PTE.D (a write) through the engine's store path (dcache + write buffer), checks U/S, R/W, CR0.WP and fills
//   the TLB; or reports a page fault (CR2, error code { U, W, P }), registered (`wk_done`). Nothing speculative walks.
//   Code: the prefetcher keeps one translation (`cp_*`: linear page -> physical page) and asks port 2 at a page
//   crossing or a restart into another page; a TLB miss (or a supervisor page at CPL 3) pushes marker 14 into the
//   prefetch FIFO and fetching stops: the decoder turns it into a C_PFC micro-op, which W turns into a walk of
//   `cm_lin` (the page the fetch stopped at) and a restart - a wrong-path fetch can never walk or fault.
//   Flushes: `tlb_flush` (CR3 / CR0 write) clears every valid bit, `tlb_inv` (INVLPG) the set of the page (all 4
//   ways: dropping more than asked is allowed), both drop the code translation.
// Self-modifying code: a store into a page the icache has fetched lines from (a 256-bit filter on physical bits
//   19:12, set at code line reads) queues an icache line invalidation (8 entries; stores wait while it is full); W
//   restarts after a store into the bytes it may have fetched (`smc_rs`), and fetching waits until that store is
//   written and its invalidation done (`smc_hold`).
// Code: cpu_icache (as a block) behind a prefetcher (linear pointer and CS limit) and the 16-entry prefetch FIFO.
// DMA writes (`snp_v`, snoop): the caches drop what they may hold of the line, as a 486 does. The dcache clears the whole
//   set (one tag write, no compare) once the pipe is empty; no access is taken before that (acc), so nothing that
//   follows the device's interrupt reads the old bytes. The icache gets an entry in the stores' invalidation queue.
// Cache control: CR0.CD (misses are read uncached, no fills; hits still used), `cache_inv` (INVD / WBINVD: the
//   dcache tags and the icache cleared; the dcache is write-through, so WBINVD writes nothing back). CR0.NW ignored.
`include "c3_jit.vh"
module c3_mem(
`ifdef DEBUG_SNAP
    output reg  [95:0]  dg_mst,             // (snapshot) the fetcher / invalidation queue / bus, spend, the engine / walk
    output reg  [63:0]  dg_fx,              // (snapshot, fetch hang) { f_ll[31:0], fp }: dwords 54, 55
`endif
    input               clk,
    input               rst_n,
`ifdef PROFILE_WHY
    output      [1:0]   why_m,              // (PROFILE_WHY: c3_why)
    output              why_c,
`endif
    input       [31:0]  cr0,
    input       [31:0]  cr3,
    input               cpl3,               // CPL 3 (the U/S checks)
    input               flush,              // drop every load not done yet (stores stay)
    // the core's data port
    input               req,
    input               wr,                 // a store from the store queue (physical address)
    input       [31:0]  addr,
    input       [3:0]   len,                // 1-8 bytes (a store: 1-4)
    input       [31:0]  wdata,
    input               rmw,                // a load that will be written back (write permission, Dirty)
    input               sys,                // (step 3) a system access (descriptor, IDT, TSS): supervisor
    input       [31:0]  tla,                // (90 MHz) the TLB look-up's address / rmw / sys for a load (as addr /
    input               trmw,               // rmw / sys when the request is a load; a store (wr) is physical and
    input               tsys,               // does not use the TLB result)
    input               wl_sys,             // (step 3) ... E's store
    input               wk_sys,             // (step 3) ... W's walk
    input       [19:0]  pa2,                // a store's second physical page (crossing a page)
    input               ucw,                // (vga) a load with an older store not yet here: VGA window -> answered slow
    output              acc,
    output              ld_done,
    output              ld_slow,            // ... the translation was not good: W walks and restarts the load
    output      [63:0]  ld_data,            // byte 0 = the byte at addr
    output              busy,               // anything not on the bus yet (I/O waits)
    // the micro-op entering W (port 2): its store's translation, registered as it enters W
    input               wl_sel,             // E holds a store (port 2 looks its address up)
    input               wl_go,              // E's micro-op moves to W
    input       [31:0]  wl_lin,
    input       [3:0]   wl_len,
    input       [31:0]  wl_nxt,             // the next instruction's EIP (self-modifying code window)
    output reg          wl_ok,              // translated, writable, Dirty set, within one page (paging off: 1)
    output reg  [19:0]  wl_pg, wl_pg2,      // physical page (and the next one, paging off)
    output reg          wl_smc,             // the store is within 512 bytes after the next instruction
    output reg          st_smc,             // (alias) the store committed the cycle before is into bytes fetched since the restart
    // the walker (W)
    input               wk_req,             // level, until wk_done
    input               wk_wr,
    input               wk_code,            // walk the code fetch's page (cm_lin)
    input               wk_two,             // also the next page (an access crossing a page)
    input       [31:0]  wk_lin,
    output reg          wk_done,            // (pulse, registered)
    output reg          wk_flt,
    output reg  [31:0]  wk_cr2,
    output reg  [2:0]   wk_err,             // { U, W, P }
    output reg  [19:0]  wk_pa, wk_pa2,
    // maintenance (W, registered pulses)
    input               tlb_flush,
    input               tlb_inv,
    input       [31:0]  tlb_inv_a,
    input               cache_inv,
    input               smc_rs,             // W restarts after a store into fetched code
    input               sq_empty,
    input               st_push,            // (step 3) W commits a store into the queue ...
    input       [19:0]  st_pg,              // ... on this physical page: in a code page -> fetch waits until it is written
    input       [19:0]  st_pg2,             // ... and the next one (a store that crosses into it)
    // code
    input               pr_reset,           // (step 4) a W restart or the front end's own (D2's fe_rs)
    input               bt_v, bt_tk,        // (step 4) BTB training: a table jump committed (registered in W)
    input       [1:0]   bt_typ,
    input       [31:0]  bt_nxt, bt_tgt,
    input               bt_clr,             // (step 4) a bad prediction found in D2 (cyc: the BTB sets of the restart's
                                            //  line and the next one are invalidated, not the whole BTB)
    input       [5:0]   gh_rs,              // (cyc) the taken-jump history F takes at a restart (E's or D2's)
    input               ph_v, ph_tk,        // (cyc) a conditional table jump resolved in E (registered): PHT training
    input       [9:0]   ph_nx,
    input       [5:0]   ph_gh,
    input               ras_push,           // (cyc) with pr_reset: D2 redirected a CALL; push its return address
    input       [31:0]  ras_eip,
    input       [2:0]   ras_sp,             // (cyc) D2's return-stack pointer: F's is set to it at every restart
    input       [31:0]  prefetch_eip,
    input       [63:0]  cs_cache,
    input               pf_accept,
    output      [171:0] pf_data,
    output              pf_empty,
    // bus
    output reg  [31:0]  avm_address,
    output reg  [31:0]  avm_writedata,
    output reg  [3:0]   avm_byteenable,
    output reg  [2:0]   avm_burstcount,
    output reg          avm_write,
    output reg          avm_read,
    input               avm_waitrequest,
    input               avm_readdatavalid,
    input       [31:0]  avm_readdata,
    input               avm_line_v,         // (line) the whole line of the accepted 4-dword read ...
    input       [127:0] avm_line,           // ... in the cycle before its first beat
    // (snoop) a DMA write went to memory
    input               snp_v,              // (pulse, registered; not while snp_busy)
    input       [31:0]  snp_a,
    output              snp_busy
);
function uc(input [31:0] p); uc = (p[31:17] == 15'h0005) || p[31:24] == 8'hE0; endfunction   // A0000-BFFFF, E0xxxxxx
function [15:0] bmask(input [3:0] o, input [3:0] l);    // the bytes [o, o + l) of a line (within it)
    bmask = ((17'd1 << l) - 17'd1) << o;
endfunction
wire         pg    = cr0[31];
wire         wp    = cr0[16];
wire         cd    = cr0[30];

//==============================================================================================================
// dcache arrays: 4 ways x 256 sets x 16 bytes; tag word { valid, tag[19:0] } (physical)
//==============================================================================================================
reg  [7:0]   ra;                            // read index (combinational: the accepted request's / the engine's)
reg          twe, dwe;
reg  [3:0]   wway;
reg  [7:0]   wa;
reg  [20:0]  twd;
reg  [15:0]  wbe;
reg  [127:0] wdl;
wire [20:0]  tq [0:3];
wire [127:0] dq [0:3];
genvar gw;
generate for(gw = 0; gw < 4; gw = gw + 1) begin : way
    reg  [20:0]  tg [0:255];
    reg  [127:0] dt [0:255];
    reg  [20:0]  t_q;
    reg  [127:0] d_q;
    integer b;
    always @(posedge clk) begin
        t_q <= tg[ra];
        d_q <= dt[ra];
        if(twe && wway[gw]) tg[wa] <= twd;
        for(b = 0; b < 16; b = b + 1) if(dwe && wway[gw] && wbe[b]) dt[wa][b*8 +: 8] <= wdl[b*8 +: 8];
    end
    assign tq[gw] = t_q;
    assign dq[gw] = d_q;
end endgenerate

//==============================================================================================================
// pipe registers
//==============================================================================================================
// S
reg          s_v, s_wr, s_one, s_rmw, s_sys, s_ucw;
reg  [31:0]  s_a, s_d;
reg  [3:0]   s_l;
reg  [19:0]  s_pa2;
// R
reg          r_v, r_ok, r_wr, r_uc, r_one, r_rmw, r_sys;
reg  [31:0]  r_a, r_d;
reg  [3:0]   r_l;
reg  [19:0]  r_pg, r_pa2;
reg          r_we;                          // a store hit: write it now
reg  [3:0]   r_way;
reg  [15:0]  r_be;
reg  [127:0] r_ld;                          // the store's bytes placed in the line
reg          r_wbp;                         // ... and into the write buffer
reg  [102:0] r_wbe;
// W2: R's write a cycle later (a load that read its set in R's cycle got the old bytes)
reg          w2_we;
reg  [7:0]   w2_idx;
reg  [3:0]   w2_way;
reg  [15:0]  w2_be;
reg  [127:0] w2_ld;
// replay: the request that was in S when R's went to the engine
reg          rp_v, rp_wr, rp_rmw, rp_sys, rp_ucw;
reg  [31:0]  rp_a, rp_d;
reg  [3:0]   rp_l;
reg  [19:0]  rp_pa2;
// engine
localparam [3:0] E_IDLE = 4'd0, E_LOOK = 4'd1, E_CMP = 4'd2, E_FILL = 4'd3, E_UNC = 4'd4, E_STW = 4'd5, E_NEXT = 4'd6,
                 E_INJ = 4'd8, E_TLB = 4'd12, E_TLB2 = 4'd7;    // (sys100 X2: bit 3 = E_INJ / E_TLB, bit 2 which)
reg  [3:0]   e_st;
reg          e_wr, e_dead, e_hit, e_done, e_wk, e_slow, e_ucf, e_rmw, e_sys;
reg  [3:0]   e_hway;
reg  [31:0]  e_a, e_d;
reg  [19:0]  e_pa2, e_lpg1;                 // the second part's physical page (store / paging off), linear page + 1
reg  [3:0]   e_n, e_rem, e_pos;
reg  [63:0]  e_res;
// (85 MHz timing) the engine keeps the read line unshifted (e_gl) and the shift (e_sh); E_NEXT selects the bytes (the
// shift was behind the tag compare / hit select of E_CMP: tag RAM -> hit (fan-out 176) -> AND-OR -> 16:1 shift)
reg  [127:0] e_gl;
reg  [3:0]   e_sh;
// (area) one rotation puts them in place: byte j of the result is the line's byte e_sh - e_pos + j, written for
// e_pos <= j < e_pos + e_n (they never pass the line's end)
wire [3:0]   e_rot  = e_sh - e_pos;
wire [255:0] e_gs   = { e_gl, e_gl } >> { e_rot, 3'b000 };
wire [63:0]  e_got  = e_gs[63:0];
wire [4:0]   e_pend = { 1'b0, e_pos } + { 1'b0, e_n };
integer      ej;
reg          eb_req, eb_line;
reg  [2:0]   eb_cnt;
reg  [3:0]   eb_be;                         // (vga) an uncached read within one dword: only its bytes (as core 2)
wire         eb_done;
reg  [1:0]   rr;                            // fill victim (round robin)
reg          wk_ed;                         // the engine finished a walker access (pulse)
// init: clear the tags (reset, INVD / WBINVD)
reg          ini;
reg  [7:0]   ini_i;
// write buffer, icache invalidation queue
reg  [3:0]   wb_n;
reg  [3:0]   iq_n;
// walker
localparam [3:0] K_IDLE = 4'd0, K_WAIT = 4'd1, K_LOOK = 4'd2, K_LK2 = 4'd3, K_PDE = 4'd4, K_PDEA = 4'd5, K_PTE = 4'd6,
                 K_PTEA = 4'd7, K_FILL = 4'd8;
reg  [3:0]   k_st;
wire         eng   = e_st != E_IDLE;
wire         r_bad = r_v && ~r_ok && ~(flush && ~r_wr);  // R's request goes to the engine (and S's is replayed)

`C3_JIT(j_acc, jit_acc, 12, clk)      // (C3_JITTER) the port takes nothing this cycle
// (snoop) sn_d: the dcache set is to be cleared; sn_w: the tag write; sn_i: the icache entry is to be queued (apart from
// sn_d: the queue may empty only after stores have been taken, which sn_d holds up)
reg          sn_d, sn_w, sn_i;
reg  [27:0]  sn_a;
wire         sn_ip;                         // the icache entry goes into iq
assign       snp_busy = sn_d || sn_w || sn_i;
assign acc = ~ini && ~eng && ~sn_d && ~sn_w && ~rp_v && ~r_bad && k_st == K_IDLE && (~wr || (wb_n <= 4'd4 && iq_n <= 4'd4)) && ~j_acc;
wire         take  = req && acc && ~(flush && ~wr);

//==============================================================================================================
// TLB: 32 sets x 4 ways; entry { tag[14:0] = linear[31:17], page[19:0], U, W, D, UC } (39 bits)
//==============================================================================================================
reg  [31:0]  tv [0:3];                      // valid bits (flops: a flush clears them at once)
reg          tw_we;
reg  [3:0]   tw_way;
reg  [4:0]   tw_set;
reg  [38:0]  tw_d;
reg  [1:0]   t_rr;                          // TLB victim (round robin)
// port 1 index: the accepted request / the replay / the engine's second page / the walker
reg  [31:0]  tl_a;                          // the request's address (identity: the physical page)
reg          tl_phys, tl_rmw, tl_sys;
reg  [31:0]  tk_a;                          // the TLB look-up (as tl_a, but a load's from tla: no store-queue term)
reg  [31:0]  k_a;                           // the walker's linear address
wire [38:0]  te1 [0:3];
wire [38:0]  te2 [0:3];
wire [31:0]  p2_a;
generate for(gw = 0; gw < 4; gw = gw + 1) begin : tlbw
    reg [38:0] tm [0:31];
    always @(posedge clk) if(tw_we && tw_way[gw]) tm[tw_set] <= tw_d;
    assign te1[gw] = tm[tk_a[16:12]];
    assign te2[gw] = tm[p2_a[16:12]];
end endgenerate
// a store's permission from an entry (CPL 3: U and W; CPL 0-2: W unless CR0.WP is clear) and its Dirty bit
// (entry bits: [3] U, [2] W, [1] D, [0] UC)
function wok(input [38:0] e, input u); wok = e[1] && (u ? (e[3] && e[2]) : (e[2] || ~wp)); endfunction
function rok(input [38:0] e, input u); rok = ~u || e[3]; endfunction
// port 1 lookup (registered: t_*)
reg  [3:0]   h1, k1;
reg  [19:0]  pg1;
reg          uc1;
integer w, k;
always @(*) begin
    pg1 = 20'd0; uc1 = 1'b0;
    for(w = 0; w < 4; w = w + 1) begin
        h1[w] = tv[w][tk_a[16:12]] && te1[w][38:24] == tk_a[31:17];
        k1[w] = h1[w] && rok(te1[w], cpl3 && ~tl_sys) && (~tl_rmw || wok(te1[w], cpl3 && ~tl_sys));
        if(h1[w]) begin pg1 = pg1 | te1[w][23:4]; uc1 = uc1 | te1[w][0]; end
    end
end
wire         tl_id = ~pg || tl_phys;        // identity: paging off, or already physical
reg          t_ok, t_hit, t_uc;
reg  [3:0]   t_way;
reg  [19:0]  t_pg;
always @(posedge clk) begin
    t_ok  <= tl_id || |k1;
    t_hit <= |h1;
    t_way <= h1;
    t_pg  <= tl_id ? tl_a[31:12] : pg1;
    t_uc  <= tl_id ? uc(tl_a) : uc1;
end

//==============================================================================================================
// S: the check
//==============================================================================================================
wire [7:0]   s_idx = s_a[11:4];
wire [3:0]   s_o   = s_a[3:0];
// (index compares, registered a cycle early - 90 MHz: s_a -> compare -> merge -> sdat -> m_data was 13 levels):
// R takes S's address and W2 R's index every cycle, S's changes on a take / a replay only, so next cycle's
// r_a[11:4] == s_idx is S's next index against S's now, and w2_idx == s_idx against R's now
wire [31:0]  s_anx = take ? addr : (e_st == E_INJ) ? rp_a : s_a;
reg          eq_r, eq_2;
always @(posedge clk) begin eq_r <= s_anx[11:4] == s_a[11:4]; eq_2 <= s_anx[11:4] == r_a[11:4]; end
wire         m_r   = r_we  && eq_r;
wire         m_2   = w2_we && eq_2;
reg  [3:0]   hit;
reg  [63:0]  sdat;
reg  [127:0] ln;
always @(*) begin
    sdat = 64'd0;
    for(w = 0; w < 4; w = w + 1) begin
        hit[w] = tq[w][20] && tq[w][19:0] == t_pg;
        for(k = 0; k < 16; k = k + 1)
            ln[k*8 +: 8] = (m_r && r_way[w] && r_be[k]) ? r_ld[k*8 +: 8] : (m_2 && w2_way[w] && w2_be[k]) ? w2_ld[k*8 +: 8] : dq[w][k*8 +: 8];
        if(hit[w]) sdat = sdat | (ln >> { s_o, 3'b000 });
    end
end
wire         s_uc  = t_uc;
wire         s_hit = |hit;
wire         s_go  = s_v && ~r_bad;
// (vga) ... or a load of the VGA window (physical A0000-BFFFF) that may not go yet: an older store has not reached
// the pipe. c3_dmem holds the loads whose linear address is in the window (always so with paging off); this catches
// the window mapped at another linear address - W restarts the load as the oldest micro-op, the store queue empty
wire         s_slw = ~s_wr && (~t_ok || (s_ucw && pg && t_pg[19:5] == 15'h0005));
wire         s_ok  = s_wr ? s_one : (s_one && ~s_uc && s_hit);
assign ld_done = (s_go && ~s_wr && (s_ok || s_slw) && ~flush) || e_done;
assign ld_slow = e_done ? e_slow : s_slw;
assign ld_data = e_done ? e_res : sdat;

// a store's line placement / write-buffer entry (from S's registers; a store's address is physical)
wire [127:0] s_ld  = { 96'd0, s_d } << { s_o, 3'b000 };
wire [7:0]   s_dbe = ((8'd1 << s_l[2:0]) - 8'd1) << s_a[1:0];
wire [63:0]  s_dd  = { 32'd0, s_d } << { s_a[1:0], 3'b000 };
// { dword address[29:0], two dwords, be0, be1, d0, d1 }
wire [102:0] s_wbe = { s_a[31:2], s_dbe[7:4] != 4'd0, s_dbe[3:0], s_dbe[7:4], s_dd[31:0], s_dd[63:32] };

//==============================================================================================================
// write buffer: 8 entries, in order; the bus writes them before any read
//==============================================================================================================
reg  [102:0] wbq [0:7];
reg  [2:0]   wb_rd, wb_wr;
reg          e_wbp;
reg  [102:0] e_wbe;
wire         wb_push = r_wbp || e_wbp;
wire [102:0] wb_in   = r_wbp ? r_wbe : e_wbe;
wire         wb_pop;
wire [102:0] wb_head = wbq[wb_rd];
always @(posedge clk) if(wb_push) wbq[wb_wr] <= wb_in;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin wb_rd <= 3'd0; wb_wr <= 3'd0; wb_n <= 4'd0; end
    else begin
        if(wb_push) wb_wr <= wb_wr + 3'd1;
        if(wb_pop)  wb_rd <= wb_rd + 3'd1;
        wb_n <= wb_n + { 3'd0, wb_push } - { 3'd0, wb_pop };
    end
end

//==============================================================================================================
// icache invalidations: a store (into the write buffer) into a page the icache read code lines from
//==============================================================================================================
// (hold) C3_CFILT_FULL (simulation only): the filter starts full, as an operating system leaves it after a while
`ifdef C3_CFILT_FULL
localparam CF_RST = 1'b1;
`else
localparam CF_RST = 1'b0;
`endif
// (sys100 M2) LUT RAM, never cleared (was: by a cache flush and reset): a page marked too many costs an icache lookup per
// store, and an operating system fills it anyway (C3_CFILT_FULL)
reg          cfilt [0:255];                 // pages code lines were read from (physical bits 19:12 ^ 27:20)
integer cfi;
initial for(cfi = 0; cfi < 256; cfi = cfi + 1) cfilt[cfi] = CF_RST;
reg  [27:0]  iq [0:7];
reg  [2:0]   iq_rd, iq_wr;
reg          iq_flush;                      // INVD / WBINVD: clear the icache
wire         iq_pop;
wire [29:0]  wb_ia   = wb_in[102:73];       // the stored dword's physical address
wire [7:0]   wb_ih   = wb_ia[17:10] ^ wb_ia[25:18];  // (the filter index: physical bits 19:12 ^ 27:20)
// (hold) a store into the line invalidated last needs no second invalidation: the line cannot be back in the icache unless a
// fill ran since (lq_v is cleared by every cycle of one; a fill's read goes after the stores in the write buffer)
reg          lq_v;
wire [27:0]  lq_a    = iq[iq_wr - 3'd1];
wire         iq_push = (wb_push && cfilt[wb_ih] && ~(lq_v && ~lq_fl && lq_a == wb_ia[29:2])) || sn_ip;
assign       sn_ip   = sn_i && ~wb_push && iq_n <= 4'd3;
wire         lq_fl;                         // a code line is being read
always @(posedge clk or negedge rst_n) if(!rst_n) lq_v <= 1'b0; else lq_v <= ~lq_fl && (lq_v || iq_push);
// (sys100 I2) written for every store (iq_push - the icache compare through lq_fl - was the write enable, -0.26 at 100 MHz):
// slot iq_wr is free (never 8 entries: acc), iq_wr / iq_n alone say whether it counts
always @(posedge clk) if(wb_push || sn_ip) iq[iq_wr] <= wb_push ? wb_ia[29:2] : sn_a;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin iq_rd <= 3'd0; iq_wr <= 3'd0; iq_n <= 4'd0; end
    else begin
        if(iq_push) iq_wr <= iq_wr + 3'd1;
        if(iq_pop)  iq_rd <= iq_rd + 3'd1;
        iq_n <= iq_n + { 3'd0, iq_push } - { 3'd0, iq_pop };
    end
end

//==============================================================================================================
// the engine's view of the current part
//==============================================================================================================
wire [7:0]   e_idx  = e_a[11:4];
wire [3:0]   e_o    = e_a[3:0];
reg  [3:0]   ehit;
always @(*) for(w = 0; w < 4; w = w + 1) ehit[w] = tq[w][20] && tq[w][19:0] == e_a[31:12];
reg  [127:0] e_line;                        // the hit way's line (E_CMP)
always @(*) begin
    e_line = 128'd0;
    for(w = 0; w < 4; w = w + 1) if(ehit[w]) e_line = e_line | dq[w];
end
reg  [31:0]  bus0, bus1, bus2, bus3;
wire [127:0] bus_line = { bus3, bus2, bus1, bus0 };
wire [127:0] e_dl     = { 96'd0, e_d } << { e_o, 3'b000 };
wire [7:0]   e_dbe    = ((8'd1 << e_n[2:0]) - 8'd1) << e_a[1:0];
wire [63:0]  e_dd     = { 32'd0, e_d } << { e_a[1:0], 3'b000 };
wire [3:0]   e_unc_n  = ({ 2'b00, e_a[1:0] } + e_n + 4'd3) >> 2;     // dwords an uncached part reads (1-3)

//==============================================================================================================
// the dcache's read index and write port; the TLB's port-1 index
//==============================================================================================================
always @(*) begin
    ra = e_st == E_INJ ? rp_a[11:4] : eng ? e_idx : addr[11:4];
    twe = 1'b0; dwe = 1'b0; wway = 4'd0; wa = 8'd0; twd = 21'd0; wbe = 16'd0; wdl = 128'd0;
    if(ini) begin twe = 1'b1; wway = 4'hF; wa = ini_i; end
    else if(r_we) begin dwe = 1'b1; wway = r_way; wa = r_a[11:4]; wbe = r_be; wdl = r_ld; end
    else if(e_st == E_FILL && eb_done) begin
        twe = 1'b1; dwe = 1'b1; wway = 4'd1 << rr; wa = e_idx; twd = { 1'b1, e_a[31:12] }; wbe = 16'hFFFF; wdl = bus_line;
    end
    else if(sn_w) begin twe = 1'b1; wway = 4'hF; wa = sn_a[7:0]; end        // (the pipe is empty)
    else if(e_st == E_STW && e_hit && wb_n <= 4'd6) begin
        dwe = 1'b1; wway = e_hway; wa = e_idx; wbe = bmask(e_o, e_n); wdl = e_dl;
    end
    // (the select is registers only: the engine / walker state)
    if(e_st == E_INJ)      begin tl_a = rp_a; tl_phys = rp_wr; tl_rmw = rp_rmw; tl_sys = rp_sys; end
    else if(e_st == E_TLB) begin tl_a = { e_lpg1, 12'd0 }; tl_phys = 1'b0; tl_rmw = e_rmw; tl_sys = e_sys; end
    else if(k_st != K_IDLE) begin tl_a = k_a; tl_phys = 1'b0; tl_rmw = 1'b0; tl_sys = 1'b0; end
    else                   begin tl_a = addr; tl_phys = wr; tl_rmw = trmw; tl_sys = tsys; end
    // (sys100 T1) written out: with tl_a here the store queue's address (addr) was still in this mux (q_rdy / m_rr -> addr -> TLB)
    // (sys100 X2) selected by single state bits. The walker's address only where its look-up is used (K_LOOK; k_st[1] = 2, 3, 6, 7)
    tk_a = e_st[3] ? (e_st[2] ? { e_lpg1, 12'd0 } : rp_a) : k_st[1] ? k_a : tla;
end

//==============================================================================================================
// the walker's view
//==============================================================================================================
reg          k_wr, k_us, k_two, k_p2, k_hit;
reg  [3:0]   k_way;
reg  [31:0]  k_pde, k_pte;
reg  [31:0]  cm_lin;                        // the code fetch's stopping point (marker 14)
wire [31:0]  k_pdea = { cr3[31:12], k_a[31:22], 2'b00 };
wire [31:0]  k_ptea = { k_pde[31:12], k_a[21:12], 2'b00 };
wire         k_u    = k_pde[2] & e_res[2];   // (with the PTE just read)
wire         k_w    = k_pde[1] & e_res[1];
wire         k_prot = (k_us && ~k_u) || (k_wr && k_us && ~k_w) || (k_wr && ~k_us && wp && ~k_w);
wire [3:0]   k_inv  = { ~tv[3][k_a[16:12]], ~tv[2][k_a[16:12]], ~tv[1][k_a[16:12]], ~tv[0][k_a[16:12]] };
wire [3:0]   k_vic  = k_inv[0] ? 4'd1 : k_inv[1] ? 4'd2 : k_inv[2] ? 4'd4 : k_inv[3] ? 4'd8 : 4'd1 << t_rr;
wire         k_idle = ~s_v && ~r_v && ~eng && ~rp_v;

//==============================================================================================================
// sequencing
//==============================================================================================================
task eng_go(input [31:0] a, input w_, input [31:0] d);      // the walker starts an engine access (a dword)
    begin
        e_st <= E_LOOK; e_wr <= w_; e_wk <= 1'b1; e_dead <= 1'b0; e_a <= a; e_d <= d; e_n <= 4'd4; e_rem <= 4'd0;
        e_pos <= 4'd0; e_res <= 64'd0; e_ucf <= 1'b0; e_slow <= 1'b0;
    end
endtask
task k_fault(input p);
    begin
        wk_done <= 1'b1; wk_flt <= 1'b1; wk_cr2 <= k_a; wk_err <= { k_us, k_wr, p }; k_st <= K_IDLE;
    end
endtask
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin sn_d <= 1'b0; sn_w <= 1'b0; sn_i <= 1'b0; end
    else begin
        sn_w <= 1'b0;
        if(snp_v) begin sn_d <= 1'b1; sn_i <= 1'b1; end
        else begin
            if(sn_d && k_idle && k_st == K_IDLE && ~ini) begin sn_d <= 1'b0; sn_w <= 1'b1; end
            if(sn_ip) sn_i <= 1'b0;
        end
    end
end
always @(posedge clk) if(snp_v) sn_a <= snp_a[31:4];
integer i;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        s_v <= 1'b0; r_v <= 1'b0; r_ok <= 1'b1; r_we <= 1'b0; r_wbp <= 1'b0; w2_we <= 1'b0; rp_v <= 1'b0;
        e_st <= E_IDLE; e_done <= 1'b0; e_wbp <= 1'b0; eb_req <= 1'b0; rr <= 2'd0; ini <= 1'b1; ini_i <= 8'd0;
        e_wk <= 1'b0; e_slow <= 1'b0; wk_ed <= 1'b0; k_st <= K_IDLE; wk_done <= 1'b0; wk_flt <= 1'b0; t_rr <= 2'd0;
        for(i = 0; i < 4; i = i + 1) tv[i] <= 32'd0;
        tw_we <= 1'b0;
    end
    else begin
        if(ini) begin ini_i <= ini_i + 8'd1; if(ini_i == 8'hFF) ini <= 1'b0; end
        else if(cache_inv) begin ini <= 1'b1; ini_i <= 8'd0; end
        e_done <= 1'b0; e_wbp <= 1'b0; wk_ed <= 1'b0; wk_done <= 1'b0; tw_we <= 1'b0;
        // S <- the accepted request, or the replayed one
        if(take) s_v <= 1'b1;
        else if(e_st == E_INJ) s_v <= rp_wr || ~flush;
        else s_v <= 1'b0;
        // R <- S (its outcome); a dropped S (behind a bad R) is kept for the replay
        r_v   <= s_go && (s_wr || ~flush);
        r_ok  <= s_ok || s_slw;
        r_we  <= s_go && s_wr && s_one && s_hit && ~s_uc;
        r_wbp <= s_go && s_wr && s_one;
        w2_we <= r_we;
        if(r_bad) begin
            e_st <= E_LOOK; e_wr <= r_wr; e_dead <= 1'b0; e_wk <= 1'b0; e_slow <= 1'b0; e_a <= { r_pg, r_a[11:0] }; e_d <= r_d;
            e_ucf <= r_uc; e_rmw <= r_rmw; e_sys <= r_sys; e_lpg1 <= r_a[31:12] + 20'd1; e_pa2 <= r_wr ? r_pa2 : r_a[31:12] + 20'd1;
            e_n   <= r_one ? r_l : 4'd0 - r_a[3:0];         // (crossing: first the bytes to the line's end, 16 - o)
            e_rem <= r_one ? 4'd0 : r_l + r_a[3:0];          // (... then l - (16 - o))
            e_pos <= 4'd0; e_res <= 64'd0;
            rp_v <= s_v && (s_wr || ~flush);
        end
        else if(flush && ~rp_wr) rp_v <= 1'b0;
        if(flush && ~e_wr && ~e_wk && eng) e_dead <= 1'b1;
        // the engine
        case(e_st)
        E_LOOK: e_st <= E_CMP;                                  // (the set is read now)
        E_CMP: begin
            e_hit <= |ehit; e_hway <= ehit;
            e_gl <= e_line; e_sh <= e_o;
            if(e_wr) e_st <= E_STW;
            else if(e_ucf || uc(e_a) || (cd && ~|ehit)) begin
                eb_req <= 1'b1; eb_line <= 1'b0; eb_cnt <= e_unc_n[2:0]; e_st <= E_UNC;
                // (vga) a device sees each enabled byte as an access (the VGA: a planar read per byte, the latches
                // loaded by the last one): read only the bytes asked for when they are in one dword
                eb_be <= e_unc_n == 4'd1 ? e_dbe[3:0] : 4'hF;
            end
            else if(|ehit) e_st <= E_NEXT;
            else begin eb_req <= 1'b1; eb_line <= 1'b1; eb_cnt <= 3'd4; e_st <= E_FILL; end
        end
        E_FILL: if(eb_done) begin
            eb_req <= 1'b0; rr <= rr + 2'd1;
            e_gl <= bus_line; e_sh <= e_o;
            e_st <= E_NEXT;
        end
        E_UNC: if(eb_done) begin
            eb_req <= 1'b0;
            e_gl <= { 32'd0, bus_line[95:0] }; e_sh <= { 2'b00, e_a[1:0] };
            e_st <= E_NEXT;
        end
        E_STW: if(wb_n <= 4'd6) begin
            e_wbp <= 1'b1; e_wbe <= { e_a[31:2], e_dbe[7:4] != 4'd0, e_dbe[3:0], e_dbe[7:4], e_dd[31:0], e_dd[63:32] };
            e_st <= E_NEXT;
        end
        E_NEXT: begin
            for(ej = 0; ej < 8; ej = ej + 1) if(~e_wr && ej >= e_pos && ej < e_pend) e_res[8*ej +: 8] <= e_got[8*ej +: 8];
            if(e_rem != 4'd0) begin
                e_n <= e_rem; e_rem <= 4'd0; e_pos <= e_n;
                e_d <= e_d >> { e_n, 3'b000 };
                if(e_a[11:4] != 8'hFF) begin e_a <= { e_a[31:12], e_a[11:4] + 8'd1, 4'd0 }; e_st <= E_LOOK; end
                else if(e_wr || ~pg) begin e_a <= { e_pa2, 12'd0 }; e_st <= E_LOOK; end      // the next page
                else e_st <= E_TLB;                                                         // (a load: translate it)
            end
            else begin
                if(e_wk) wk_ed <= 1'b1;
                else e_done <= ~e_wr && ~e_dead && ~flush;
                e_st <= rp_v ? E_INJ : E_IDLE;
            end
        end
        E_TLB: e_st <= E_TLB2;                                  // (port 1 looks the linear page + 1 up now)
        E_TLB2: begin
            if(t_ok) begin e_a <= { t_pg, 12'd0 }; e_ucf <= t_uc; e_st <= E_LOOK; end
            else begin e_done <= ~e_dead && ~flush; e_slow <= 1'b1; e_st <= rp_v ? E_INJ : E_IDLE; end
        end
        E_INJ: begin rp_v <= 1'b0; e_st <= E_IDLE; end
        default: ;
        endcase
        // the walker (W's request; the pipe empty: acc is low while it works)
        case(k_st)
        K_IDLE: if(wk_req && ~wk_done) begin
            k_a <= wk_code ? cm_lin : wk_lin; k_wr <= wk_wr && ~wk_code; k_us <= cpl3 && (wk_code || ~wk_sys); k_two <= wk_two && ~wk_code; k_p2 <= 1'b0;
            k_st <= K_WAIT;
        end
        K_WAIT: if(k_idle) k_st <= K_LOOK;
        K_LOOK: k_st <= K_LK2;                                  // (port 1 looks k_a up now)
        K_LK2: begin
            k_hit <= t_hit; k_way <= t_hit ? t_way : k_vic;
            eng_go(k_pdea, 1'b0, 32'd0); k_st <= K_PDE;
        end
        K_PDE: if(wk_ed) begin
            k_pde <= e_res[31:0];
            if(~e_res[0]) k_fault(1'b0);
            else if(~e_res[5]) begin eng_go(k_pdea, 1'b1, e_res[31:0] | 32'h20); k_st <= K_PDEA; end
            else begin eng_go({ e_res[31:12], k_a[21:12], 2'b00 }, 1'b0, 32'd0); k_st <= K_PTE; end
        end
        K_PDEA: if(wk_ed) begin eng_go(k_ptea, 1'b0, 32'd0); k_st <= K_PTE; end
        K_PTE: if(wk_ed) begin
            k_pte <= e_res[31:0];
            if(~e_res[0]) k_fault(1'b0);
            else if(k_prot) k_fault(1'b1);
            else if(~e_res[5] || (k_wr && ~e_res[6])) begin
                eng_go(k_ptea, 1'b1, e_res[31:0] | 32'h20 | (k_wr ? 32'h40 : 32'h0));
                k_pte <= e_res[31:0] | 32'h20 | (k_wr ? 32'h40 : 32'h0);
                k_st <= K_PTEA;
            end
            else k_st <= K_FILL;
        end
        K_PTEA: if(wk_ed) k_st <= K_FILL;
        K_FILL: begin
            tw_we <= 1'b1; tw_way <= k_way; tw_set <= k_a[16:12];
            tw_d <= { k_a[31:17], k_pte[31:12], k_pde[2] & k_pte[2], k_pde[1] & k_pte[1], k_pte[6], k_pte[4] || uc({ k_pte[31:12], 12'd0 }) };
            if(~k_hit) t_rr <= t_rr + 2'd1;
            if(k_p2) wk_pa2 <= k_pte[31:12]; else wk_pa <= k_pte[31:12];
            if(k_two && ~k_p2) begin k_p2 <= 1'b1; k_a <= { k_a[31:12] + 20'd1, 12'd0 }; k_st <= K_LOOK; end
            else begin wk_done <= 1'b1; wk_flt <= 1'b0; k_st <= K_IDLE; end
        end
        default: k_st <= K_IDLE;
        endcase
        // TLB valid bits: a fill, a flush (CR3 / CR0), INVLPG (the page's set)
        if(tw_we) tv[0][tw_set] <= tv[0][tw_set] | tw_way[0];
        if(tw_we) tv[1][tw_set] <= tv[1][tw_set] | tw_way[1];
        if(tw_we) tv[2][tw_set] <= tv[2][tw_set] | tw_way[2];
        if(tw_we) tv[3][tw_set] <= tv[3][tw_set] | tw_way[3];
        if(tlb_flush) for(i = 0; i < 4; i = i + 1) tv[i] <= 32'd0;
        else if(tlb_inv) for(i = 0; i < 4; i = i + 1) tv[i][tlb_inv_a[16:12]] <= 1'b0;
    end
end
always @(posedge clk) begin
    if(take) begin s_wr <= wr; s_a <= addr; s_d <= wdata; s_l <= len; s_rmw <= rmw; s_sys <= sys; s_pa2 <= pa2; s_ucw <= ucw; s_one <= { 1'b0, addr[3:0] } + { 1'b0, len } <= 5'd16; end
    else if(e_st == E_INJ) begin s_wr <= rp_wr; s_a <= rp_a; s_d <= rp_d; s_l <= rp_l; s_rmw <= rp_rmw; s_sys <= rp_sys; s_pa2 <= rp_pa2; s_ucw <= rp_ucw; s_one <= { 1'b0, rp_a[3:0] } + { 1'b0, rp_l } <= 5'd16; end
    r_wr <= s_wr; r_a <= s_a; r_d <= s_d; r_l <= s_l; r_uc <= s_uc; r_one <= s_one; r_rmw <= s_rmw; r_sys <= s_sys; r_pg <= t_pg; r_pa2 <= s_pa2;
    r_way <= hit; r_be <= bmask(s_o, s_l); r_ld <= s_ld; r_wbe <= s_wbe;
    w2_idx <= r_a[11:4]; w2_way <= r_way; w2_be <= r_be; w2_ld <= r_ld;
    if(r_bad) begin rp_wr <= s_wr; rp_a <= s_a; rp_d <= s_d; rp_l <= s_l; rp_rmw <= s_rmw; rp_sys <= s_sys; rp_pa2 <= s_pa2; rp_ucw <= s_ucw; end
end
assign busy = s_v || r_v || eng || rp_v || wb_n != 4'd0 || avm_write || k_st != K_IDLE;

//==============================================================================================================
// port 2: the micro-op entering W (a store). (85 MHz timing) The code fetch's page has its own read port (tlbc below):
// port 2 looked up `wl_sel ? wl_lin : fp`, and fp's wire from the fetch logic plus that mux (fan-out 182) was the
// worst path into wl_ok / wl_pg / ct_pg_r. wl_ok / wl_pg are used only for a store (c3_commit: w_st), and a store in
// E means wl_sel: their values for a store are unchanged.
//==============================================================================================================
reg  [3:0]   h2, s2, c2;
reg  [19:0]  pg2;
reg          uc2;
wire [31:0]  pf_linear;
assign p2_a = wl_lin;
always @(*) begin
    pg2 = 20'd0; uc2 = 1'b0;
    for(w = 0; w < 4; w = w + 1) begin
        h2[w] = tv[w][p2_a[16:12]] && te2[w][38:24] == p2_a[31:17];
        s2[w] = h2[w] && rok(te2[w], cpl3 && ~(wl_sel && wl_sys)) && wok(te2[w], cpl3 && ~(wl_sel && wl_sys));
        c2[w] = h2[w] && rok(te2[w], cpl3);
        if(h2[w]) begin pg2 = pg2 | te2[w][23:4]; uc2 = uc2 | te2[w][0]; end
    end
end
wire [31:0]  cs_base  = { cs_cache[63:56], cs_cache[39:16] };
wire [12:0]  wl_end   = { 1'b0, wl_lin[11:0] } + { 9'd0, wl_len };
wire [31:0]  wl_dist  = wl_lin + ~cs_base + ~wl_nxt + 32'd2;            // store - (CS base + next EIP)
wire [7:0]   wl_h     = wl_lin[13:6] ^ wl_lin[21:14];
wire [15:0]  wl_b2    = wl_lin[21:6] + 16'd1;
wire [7:0]   wl_h2    = wl_b2[7:0] ^ wl_b2[15:8];
// (cyc) a second hash of the block (a Bloom filter of two: a store restarts only when both say "fetched"; data 16 KB
//  from code no longer aliases on the first hash alone)
wire         wl_x     = { 1'b0, wl_lin[5:0] } + { 3'd0, wl_len } > 7'd64;     // the store crosses into the next block
always @(posedge clk or negedge rst_n)
    if(!rst_n) begin ws_v <= 1'b0; ws_x <= 1'b0; ws_h <= 8'd0; ws_h2 <= 8'd0; end
    else begin
        if(pr_reset) ws_v <= 1'b0; else if(wl_go) ws_v <= wl_sel; else if(st_push) ws_v <= 1'b0;
        if(wl_go) begin ws_h <= wl_h; ws_h2 <= wl_h2; ws_x <= wl_x; ws_b <= wl_lin[11:6]; end
    end
always @(posedge clk) if(wl_go) begin
    wl_ok  <= ~pg || (|s2 && wl_end <= 13'h1000);
    wl_pg  <= pg ? pg2 : wl_lin[31:12];
    wl_pg2 <= wl_lin[31:12] + 20'd1;
    wl_smc <= wl_dist[31:9] == 23'd0;
end

//==============================================================================================================
// code (build step 4): F - the fetch pointer with the BTB and the return stack, c3_icache (one read a cycle), the
// fetch FIFO (8 entries; c3_fetch's ring takes one a cycle)
//==============================================================================================================
// R (the read): the line at `fp` is read from the icache and, in the same cycle, looked up in the BTB (128 lines,
//   direct mapped, LUT RAM: { tag fp[22:11], end offset, type, 2-bit counter, target linear }, valid bits in flops):
//   a taken prediction (a jump / call / return, or a conditional one with counter >= 2, ending at or after fp's byte)
//   ends the line's bytes at the jump's last byte and the next fp is its target (a return: the return stack's top;
//   a call pushes the address after it); else the next fp is the next line. All from registers, into fp.
// C (the compare, the cycle after): tag compare (c3_icache) -> a hit pushes the FIFO entry { tk, target EIP, start
//   offset, byte count, line }; a miss cancels the read R issued in the same cycle (fp and the return stack do not
//   move), reads the line from the bus (registered request), installs it (unless uncached) and pushes it from the
//   bus registers, then R goes on.
// The CS limit is a linear one (f_ll = base + limit, registered); a line past it pushes the limit marker instead
// (D1 then decodes what is in the ring), the line holding it is cut there. Paging: one translated code page (cp_*):
// a jump into another page, or the next line in another page, stops R until port 2 has looked the page up (when E
// holds no store and nothing is in flight); a miss pushes the page marker and stops (`ct_miss`).
// Training: W's committed table jumps (bt_*, registered in c3_commit) -> the branch's last byte and the target as
// linear addresses (registered) -> the BTB entry is read on a second port and rewritten (taken: allocate / counter
// up, target; not taken and the entry is this branch: counter down). `bt_clr` (D2 found a mark that was not at an
// instruction's end) clears every valid bit.
wire         readcode_do, readcode_done, readcode_partial_done;
wire [31:0]  readcode_address;
reg  [31:0]  bus_code;
wire [31:0]  cs_limit = cs_cache[55] ? { cs_cache[51:48], cs_cache[15:0], 12'hFFF } : { 12'd0, cs_cache[51:48], cs_cache[15:0] };
(* keep = "true" *) wire [31:0] r_lin = cs_base + prefetch_eip;    // (cyc: kept - fp's next-value select stays after the add)
(* use_dsp = "yes" *) reg [32:0] f_ll;                                  // the last byte within the CS limit, linear (bit 32: no limit)
always @(posedge clk) f_ll <= { 1'b0, cs_base } + { 1'b0, cs_limit };
reg  [31:0]  fp;
reg          f_on;                                  // fetching (off after a marker, until a restart)
assign       pf_linear = fp;
wire         f_past = ~f_ll[32] && fp > f_ll[31:0];
wire         f_atl  = ~f_ll[32] && fp[31:4] == f_ll[31:4];
// BTB (cyc: 64 sets x 4 ways - four jumps of a 16-byte line; was 128 x 2). Entry { tag fp[22:10], end offset, type,
// 2-bit counter, target linear }, LUT RAM; valid bits in flops. Each way's hit, limit check, byte count and page crossing
// are made beside the others'; "first taken from fp on" is a pairwise compare of the ends; the way select (one-hot
// AND-OR) last. The first taken way past the limit means the later ones are past it too.
reg          t1_v, t1_tk;
reg  [1:0]   t1_typ;
reg  [31:0]  t1_lin, t1_tgt;
wire [5:0]   f_bi  = fp[9:4];
wire [5:0]   bt_i  = t1_lin[9:4];
wire         bt_we;
wire [3:0]   bt_ws;                                 // the way written (one-hot)
wire [52:0]  bt_wd;
// (sys100 M3) the write one clock later, from registers (t1_lin -> compare -> way -> write enables was -0.5 at 100 MHz),
// and the clear of a bad prediction's two sets in two clocks (bc_*)
reg          t2_we, t2_tk;
reg  [3:0]   t2_ws;
reg  [5:0]   t2_i;
reg  [52:0]  t2_wd;
wire         bc_we;
wire [5:0]   bc_i;
wire [3:0]   f_vl, bt_vl;
// return stack (8, circular; no repair after a restart)
reg  [31:0]  ras [0:7];
reg  [2:0]   rsp;
// A push is written one clock later from rw_* (85 MHz: fp -> BTB compare -> push / return address was one clock into
// the LUT RAM's write port); until then the top reads it from rw_d.
reg          rw_v;
reg  [2:0]   rw_a;
reg  [31:0]  rw_d;
wire [31:0]  ras_top = (rw_v && rw_a == rsp - 3'd1) ? rw_d : ras[rsp - 3'd1];
wire         f_rx  = ras_top[31:12] != fp[31:12];
wire [3:0]   f_t, f_ok, bt_h;
// (cyc) pattern table for conditional jumps (gshare): four banks of 64 2-bit counters (bank = the jump's last byte
// [1:0], row = fp[9:4] ^ the taken-jump history), stored as counter ^ 2 (LUT RAM starts at 0 = weakly taken). F's
// history shifts at each predicted-taken read; at a restart it is E's (a W restart) or D2's (fe_rs). Training: E's
// conditional jumps (registered there) -> the last byte's linear address (registered) -> read-modify-write.
reg  [5:0]   gh_f;
reg          p_v, p_tk;
reg  [5:0]   p_i;
reg  [1:0]   p_b;
wire [5:0]   f_pi = fp[9:4] ^ gh_f;
wire [1:0]   f_pc [0:3];                            // each bank's counter (stored form) at fp's row
wire [9:0]   ph_end = cs_base[9:0] + ph_nx - 10'd1;
always @(posedge clk) begin p_v <= rst_n && ph_v; p_tk <= ph_tk; p_i <= ph_end[9:4] ^ ph_gh; p_b <= ph_end[1:0]; end
genvar pb;
generate for(pb = 0; pb < 4; pb = pb + 1) begin : pht
    reg  [1:0] pm [0:63];
    wire [1:0] tc = pm[p_i] ^ 2'b10;
    wire [1:0] nc = p_tk ? (tc == 2'd3 ? 2'd3 : tc + 2'd1) : (tc == 2'd0 ? 2'd0 : tc - 2'd1);
    always @(posedge clk) if(p_v && p_b == pb) pm[p_i] <= nc ^ 2'b10;
    assign f_pc[pb] = pm[f_pi];
end endgenerate
wire [3:0]   f_e [0:3];
wire [20:0]  bt_ew [0:3];
wire [4:0]   f_nw [0:3];
wire [31:0]  f_tw [0:3];
wire [1:0]   f_yw [0:3];
wire [3:0]   f_xw;
// (stallw) C3_BTB_STRESS (simulation only): F's lookup ignores the tag - every entry of the set predicts in every 1 KB
// block, so stale / aliased predictions land on arbitrary bytes all the time (a real alias needs code 8 MB apart).
// Mispredictions must stay invisible: the lockstep regression under it exercises D2's / E's / W's recovery.
`ifdef C3_BTB_STRESS
localparam [12:0] BT_TM = 13'h0000;
`else
localparam [12:0] BT_TM = 13'h1FFF;
`endif
genvar bw;
generate for(bw = 0; bw < 4; bw = bw + 1) begin : btw
    // (area) the target apart from the rest: training reads only the tag, end, type and counter, and a jump not taken
    // leaves its target alone
    reg  [20:0] m  [0:63];
    reg  [31:0] mg [0:63];
    wire [52:0] fe = { m[f_bi], mg[f_bi] };
    assign bt_ew[bw] = m[bt_i];
    always @(posedge clk) if(t2_we && t2_ws[bw]) m[t2_i] <= t2_wd[52:32];
    always @(posedge clk) if(t2_we && t2_ws[bw] && t2_tk) mg[t2_i] <= t2_wd[31:0];
    // (sys100 M3) the valid bits beside the entries (LUT RAM; were flip-flops): one write a clock, a clear first
    reg        vm [0:63];
    integer    vi;
    initial for(vi = 0; vi < 64; vi = vi + 1) vm[vi] = 1'b0;
    always @(posedge clk) if(bc_we || (t2_we && t2_ws[bw])) vm[bc_we ? bc_i : t2_i] <= ~bc_we;
    assign f_vl[bw] = vm[f_bi];
    assign bt_vl[bw] = vm[bt_i];
    assign f_e[bw]  = fe[39:36];
    assign f_yw[bw] = fe[35:34];
    assign f_t[bw]  = f_vl[bw] && ((fe[52:40] ^ fp[22:10]) & BT_TM) == 13'd0 && fe[39:36] >= fp[3:0] && (fe[35:34] != 2'd0 || ~f_pc[fe[37:36]][1]);
    assign f_ok[bw] = f_t[bw] && ~(f_atl && fe[39:36] > f_ll[3:0]);
    assign f_nw[bw] = { 1'b0, fe[39:36] } - { 1'b0, fp[3:0] } + 5'd1;
    assign f_tw[bw] = fe[35:34] == 2'd3 ? ras_top : fe[31:0];
    assign f_xw[bw] = fe[35:34] == 2'd3 ? f_rx : fe[31:12] != fp[31:12];
    assign bt_h[bw] = bt_vl[bw] && bt_ew[bw][20:8] == t1_lin[22:10] && bt_ew[bw][7:4] == t1_lin[3:0];
end endgenerate
// the first predicted-taken way from fp on (ends differ within a set; ties go to the lower way)
function fst(input [1:0] i);
    integer j;
    begin
        fst = f_t[i];
        for(j = 0; j < 4; j = j + 1)
            if(j != i) fst = fst && (~f_t[j] || (j > i ? f_e[i] <= f_e[j] : f_e[i] < f_e[j]));
    end
endfunction
wire [3:0]   f_s   = { fst(2'd3), fst(2'd2), fst(2'd1), fst(2'd0) };
wire         f_tk  = |f_ok;
function [31:0] ao32(input [3:0] sl, input [31:0] a0, input [31:0] a1, input [31:0] a2, input [31:0] a3);
    ao32 = ({32{sl[0]}} & a0) | ({32{sl[1]}} & a1) | ({32{sl[2]}} & a2) | ({32{sl[3]}} & a3);
endfunction
wire [31:0]  f_btgt = ao32(f_s, f_tw[0], f_tw[1], f_tw[2], f_tw[3]);
wire [3:0]   f_bend = ao32(f_s, f_e[0], f_e[1], f_e[2], f_e[3]);
wire [1:0]   f_btyp = ao32(f_s, f_yw[0], f_yw[1], f_yw[2], f_yw[3]);
wire [4:0]   f_nn  = { 1'b0, f_atl ? f_ll[3:0] : 4'hF } - { 1'b0, fp[3:0] } + 5'd1;
wire [4:0]   f_n   = ~f_tk ? f_nn : ao32(f_s, f_nw[0], f_nw[1], f_nw[2], f_nw[3]);
wire         f_xpg = ~f_tk ? fp[11:4] == 8'hFF : |(f_s & f_xw);     // the next read is in another page
(* keep = "true" *) wire [27:0] fp_s = fp[31:4] + 28'd1;      // (cyc: kept - the f_tk select after the carry chain)
wire [31:0]  fp_nx = f_tk ? f_btgt : { fp_s, 4'h0 };
wire [31:0]  f_ret = f_bend == 4'hF ? { fp_s, 4'h0 } : { fp[31:4], f_bend + 4'd1 };
// stages
localparam [1:0] F_RUN = 2'd0, F_FILL = 2'd1, F_INV = 2'd2, F_FINV = 2'd3;
reg  [1:0]   f_st;
reg          c_v, c_tk, c_cd, c_dead, f_rq;
reg  [31:0]  c_a, c_tgt;
reg  [19:0]  c_pa;
reg  [4:0]   c_n;
reg          f_undo;                                // (sys100 N1) ... and what the read before them was
reg  [31:0]  fp_o, m_a, m_teip;
reg  [5:0]   gh_o;
reg  [2:0]   rsp_o;
reg  [19:0]  m_pa;
reg  [4:0]   m_n;
reg          m_tk, m_cd;
reg  [3:0]   pq_n;
// (step 4) self-modifying code with predicted fetch: the code fetched since the last restart may be anywhere, so the
// 64-byte blocks read (hashed to 256 bits) are kept (`f_seen`, cleared at a restart); a store into one restarts after it
// (wl_smc). While the store is between E->W and its commit, F reads no block of its hash (`ws_blk`); after the commit the
// code-page filter's smc_hold covers it.
// (sys100 M1) LUT RAM holding the number of the restart the block was last read after (6 bits, `f_ep`); "seen" = the present
// number, so a restart only counts (were 2 x 256 flip-flops cleared at once, with four 256:1 selects). An entry left 64
// restarts ago reads as seen: one restart too many, as a hash collision.
reg  [5:0]   f_ep;
reg  [5:0]   fs_a [0:255];
reg  [5:0]   fs_b [0:255];
integer fsi;
initial for(fsi = 0; fsi < 256; fsi = fsi + 1) begin fs_a[fsi] = 6'd0; fs_b[fsi] = 6'd0; end
reg  [7:0]   ws_h, ws_h2;
reg          ws_v, ws_x;
reg  [5:0]   ws_b;                                  // (hold) the store's 64-byte block in its page (physical = linear)
wire [7:0]   fh_f   = fp[13:6] ^ fp[21:14];
wire         ws_blk = ws_v && (fh_f == ws_h || (ws_x && fh_f == ws_h2));
// (alias) `f_seen` / `f_seen2` keep the PHYSICAL blocks read since the last restart (set from C's registers), and a store is
// checked when it commits, by its physical address: a store through another linear address of the same page is seen too
// (as on a 486, whose cache is physical). The answer (`st_smc`, a register) reaches W the cycle after the store: the next
// instruction to end restarts what follows it. Bytes that follow the store directly are wl_dist's (they need no jump).
wire [21:0]  cs_blk  = { c_pa[15:0], c_a[11:6] };                       // C's block, physical bits 27:6
wire [7:0]   ch_f    = cs_blk[7:0] ^ cs_blk[15:8];
wire [7:0]   ch_g    = { cs_blk[3:0], cs_blk[7:4] } ^ cs_blk[15:8] ^ { 2'd0, cs_blk[21:16] };
wire [21:0]  sp_blk  = { st_pg[15:0], ws_b };
wire [21:0]  sp_blk2 = { ws_b == 6'h3F ? st_pg2[15:0] : st_pg[15:0], ws_b + 6'd1 };
wire [7:0]   sh_f    = sp_blk[7:0] ^ sp_blk[15:8];
wire [7:0]   sh_g    = { sp_blk[3:0], sp_blk[7:4] } ^ sp_blk[15:8] ^ { 2'd0, sp_blk[21:16] };
wire [7:0]   sh_f2   = sp_blk2[7:0] ^ sp_blk2[15:8];
wire [7:0]   sh_g2   = { sp_blk2[3:0], sp_blk2[7:4] } ^ sp_blk2[15:8] ^ { 2'd0, sp_blk2[21:16] };
always @(posedge clk or negedge rst_n) if(!rst_n) f_ep <= 6'd1; else if(pr_reset) f_ep <= f_ep + 6'd1;
always @(posedge clk) if(c_v) begin fs_a[ch_f] <= f_ep; fs_b[ch_g] <= f_ep; end    // (at a restart: the old number)
wire         fs_h1   = fs_a[sh_f] == f_ep && fs_b[sh_g] == f_ep;
wire         fs_h2   = fs_a[sh_f2] == f_ep && fs_b[sh_g2] == f_ep;
wire         st_hit  = fs_h1 || (c_v && cs_blk == sp_blk) || (ws_x && (fs_h2 || (c_v && cs_blk == sp_blk2)));
// synthesis translate_off
reg  [255:0] f_seen, f_seen2;               // the exact lists: a hit there must be one here
integer      fs_n, fs_x;
initial begin fs_n = 0; fs_x = 0; end
always @(posedge clk or negedge rst_n)
    if(!rst_n || pr_reset) begin f_seen <= 256'd0; f_seen2 <= 256'd0; end
    else if(c_v) begin f_seen[ch_f] <= 1'b1; f_seen2[ch_g] <= 1'b1; end
wire         fs_e1 = f_seen[sh_f] && f_seen2[sh_g], fs_e2 = f_seen[sh_f2] && f_seen2[sh_g2];
always @(posedge clk) if(rst_n && st_push) begin
    fs_n = fs_n + 1;
    if((fs_e1 && ~fs_h1) || (ws_x && fs_e2 && ~fs_h2)) $display("[c3] ERROR %0t a store into fetched code missed", $time);
    if((fs_h1 && ~fs_e1) || (ws_x && fs_h2 && ~fs_e2)) fs_x = fs_x + 1;
end
final if($test$plusargs("memst")) $display("[c3 memst] %0d stores, %0d false seen, %0d jumps trained", fs_n, fs_x, bt_nn);
// synthesis translate_on
// a read R issues in the cycle the store commits (`pend` holds the later ones): compared the cycle after, from C
reg          sl_v, sl_x;
reg  [21:0]  sl_b, sl_b2;
wire         sl_hit  = sl_v && c_v && (cs_blk == sl_b || (sl_x && cs_blk == sl_b2));
always @(posedge clk or negedge rst_n)
    if(!rst_n) begin st_smc <= 1'b0; sl_v <= 1'b0; sl_x <= 1'b0; sl_b <= 22'd0; sl_b2 <= 22'd0; end
    else begin
        st_smc <= ~pr_reset && ((st_push && st_hit) || sl_hit);
        sl_v <= st_push && ~pr_reset; sl_x <= ws_x; sl_b <= sp_blk; sl_b2 <= sp_blk2;
    end
wire         ic_hit, ic_busy, ic_clr_done;
wire [127:0] ic_line;
wire         ic_cd    = pg ? cp_cd : cd;
assign       lq_fl    = f_st == F_FILL || f_st == F_FINV || c_miss;
wire         f_idle   = f_st == F_RUN && ~c_v && ~ic_busy;
wire         sp_blkd;
wire         rd_go    = f_on && f_st == F_RUN && ~ic_busy && ~pr_reset && ~smc_hold && ~pend[fp[11:6]] && (~pg || cp_ok) && pq_n <= 4'd5 &&
                        iq_n <= 4'd2 && ~iq_flush && ~f_past && ~ws_blk && ~sp_blkd;
wire         c_miss   = c_v && ~ic_hit;
wire         f_acc    = rd_go && ~c_miss;           // R's read goes on (a miss in C cancels it)
wire         inv_rd   = f_idle && iq_n != 4'd0 && ~pr_reset && ~rd_go;   // (one read port: a fetch goes first while the queue is short)
// (gate) an invalidation while the miss waits for `spend` (its read not on the bus yet: it goes after the stores now
// in the write buffer, so it cannot bring older bytes than the invalidation). Without it: the read waits until the
// stores have left the store queue, the stores wait for room in iq (acc: iq_n <= 4), and iq empties only in F_RUN -
// a deadlock (C3h1 on the board: Win95 splash, HMA code page 0x103 and the stack page 0x086 share a spend bit; Quake).
wire         rc_sblk;
wire         inv_fl   = f_st == F_FILL && rc_sblk && ~ic_busy && iq_n != 4'd0 && ~pr_reset;
assign       iq_pop   = f_st == F_INV || f_st == F_FINV;
wire         c_push   = c_v && ic_hit && ~pr_reset;
`ifdef PROFILE_WHY
assign       why_m    = k_st != K_IDLE ? 2'd3 : e_st == E_UNC ? 2'd2 : (eng || r_bad) ? 2'd1 : 2'd0;
assign       why_c    = f_st == F_FILL;
`endif
wire         fill_dn  = f_st == F_FILL && ~f_rq && readcode_done;
wire         l_push   = f_on && f_past && f_idle && ~pr_reset && pq_n <= 4'd7 && ~ct_v;      // the limit marker
// the translation (paging)
reg          cp_v, cp_ok, cp_cd;
reg  [19:0]  cp_lin, cp_pa;
reg          ct_v, ct_miss, smc_hold;
reg  [63:0]  pend;                                  // (hold) blocks (by page offset) of the committed stores not yet written / invalidated
wire         st_cf    = st_push && (cfilt[st_pg[7:0] ^ st_pg[15:8]] || (ws_x && cfilt[st_pg2[7:0] ^ st_pg2[15:8]]));
// (sys100 M5) set one clock later, from registers (page -> filter -> 64 enables was -0.63 at 100 MHz); in the clock between,
// F does not read the store's blocks at all (sp_blkd), code page or not
reg          sp_v, sp_cf, sp_x;
reg  [5:0]   sp_b, sp_b1;
always @(posedge clk or negedge rst_n) if(!rst_n) sp_v <= 1'b0; else sp_v <= st_push;
always @(posedge clk) begin sp_cf <= st_cf; sp_x <= ws_x; sp_b <= ws_b; sp_b1 <= ws_b + 6'd1; end
assign       sp_blkd  = sp_v && (fp[11:6] == sp_b || (sp_x && fp[11:6] == sp_b1));
wire         st_dn    = sq_empty && k_idle && wb_n == 4'd0 && iq_n == 4'd0 && ~avm_write && f_st != F_INV && f_st != F_FINV;
always @(posedge clk or negedge rst_n)
    if(!rst_n) pend <= 64'd0;
    else if(sp_v && sp_cf) pend <= pend | (64'd1 << sp_b) | ({ 63'd0, sp_x } << sp_b1);
    else if(st_dn) pend <= 64'd0;
// synthesis translate_off
reg  [63:0]  pend_x;                        // the list as it was set in the store's own cycle: no read may go into it
always @(posedge clk or negedge rst_n)
    if(!rst_n) pend_x <= 64'd0;
    else if(st_cf) pend_x <= (st_dn ? 64'd0 : pend_x) | (64'd1 << ws_b) | ({ 63'd0, ws_x } << (ws_b + 6'd1));
    else if(st_dn) pend_x <= 64'd0;
always @(posedge clk) if(rst_n && rd_go && pend_x[fp[11:6]]) $display("[c3] ERROR %0t a code read into a held block", $time);
// synthesis translate_on
wire         tinv_now = tlb_flush || tlb_inv;
wire         ct_want  = pg && ~cp_ok && ~ct_miss && ~pr_reset && ~ct_v && f_on && f_idle;
// (85 MHz timing) the code fetch's TLB read port: a copy of each way's tag / page / U / UC (LUT RAM, written with
// the TLB by the same registered port), read at fp; the valid bits are the TLB's own (tv). The same compare and
// verdict as port 2's c2 / pg2 / uc2 for p2_a = fp.
wire [36:0]  tc [0:3];                              // { tag lin[31:17], page, U, UC }
generate for(gw = 0; gw < 4; gw = gw + 1) begin : tlbc
    reg [36:0] cm [0:31];
    always @(posedge clk) if(tw_we && tw_way[gw]) cm[tw_set] <= { tw_d[38:4], tw_d[3], tw_d[0] };
    assign tc[gw] = cm[fp[16:12]];
end endgenerate
reg  [3:0]   hc, cc;
reg  [19:0]  pgc;
reg          ucc;
always @(*) begin
    pgc = 20'd0; ucc = 1'b0;
    for(w = 0; w < 4; w = w + 1) begin
        hc[w] = tv[w][fp[16:12]] && tc[w][36:22] == fp[31:17];
        cc[w] = hc[w] && (~cpl3 || tc[w][1]);
        if(hc[w]) begin pgc = pgc | tc[w][21:2]; ucc = ucc | tc[w][0]; end
    end
end
wire         ct_good  = |cc;
reg          ct_good_r, ct_uc_r;
reg  [19:0]  ct_pg_r;
wire         t_push   = ct_v && ~pr_reset && ~ct_good_r;                            // the page marker
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin cp_v <= 1'b0; cp_ok <= 1'b0; ct_v <= 1'b0; ct_miss <= 1'b0; smc_hold <= 1'b0; cm_lin <= 32'd0; end
    else begin
        ct_v <= ct_want && ~wl_sel;
        if(ct_want && ~wl_sel) begin ct_good_r <= ct_good; ct_pg_r <= pgc; ct_uc_r <= ucc; end
        if(pr_reset) begin
            cp_ok <= pg && cp_v && ~tinv_now && r_lin[31:12] == cp_lin;
            ct_miss <= 1'b0; ct_v <= 1'b0;
            if(tinv_now) cp_v <= 1'b0;
        end
        else if(tinv_now) begin cp_v <= 1'b0; cp_ok <= 1'b0; end
        else if(ct_v) begin                         // (no read goes on while the page is looked up: f_acc is 0)
            if(ct_good_r) begin cp_v <= 1'b1; cp_ok <= 1'b1; cp_lin <= fp[31:12]; cp_pa <= ct_pg_r; cp_cd <= ct_uc_r; end
            else begin ct_miss <= 1'b1; cm_lin <= fp; end
        end
        else if(rd_go && f_xpg) cp_ok <= 1'b0;
        else if(f_undo) cp_ok <= cp_v;              // (N1: the page fp went back to)
        if(smc_rs) smc_hold <= 1'b1;
        else if(sq_empty && k_idle && wb_n == 4'd0 && iq_n == 4'd0 && ~avm_write) smc_hold <= 1'b0;
    end
end
// fp, the C stage, the fill / invalidation sequencing
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        fp <= 32'hFFFFFFF0; f_on <= 1'b1; f_st <= F_RUN; c_v <= 1'b0; c_dead <= 1'b0; f_rq <= 1'b0; rsp <= 3'd0; gh_f <= 6'd0; f_undo <= 1'b0;
    end
    else begin
        f_rq <= 1'b0;
        // (sys100 N1) fp, the history, the return stack's pointer and C's registers move with every read, hit or miss in C (the
        // icache's compare was their enable, -0.37 at 100 MHz); a read a miss cancelled is taken back the clock after, when the
        // fill has begun and nothing looks at them. C's missed line is kept in m_* for the fill.
        f_undo <= rd_go && c_miss;
        if(pr_reset) begin fp <= r_lin; f_on <= 1'b1; gh_f <= gh_rs; end
        else begin
            if(rd_go) fp <= fp_nx; else if(f_undo) fp <= fp_o;
            if(rd_go) begin if(f_tk) gh_f <= { gh_f[3:0], f_bend[1:0] ^ f_bend[3:2] }; end
            else if(f_undo) gh_f <= gh_o;
            if(l_push || t_push) f_on <= 1'b0;
        end
        if(rd_go && f_tk && f_btyp == 2'd2) rsp <= rsp + 3'd1;
        else if(rd_go && f_tk && f_btyp == 2'd3) rsp <= rsp - 3'd1;
        else if(f_undo && ~pr_reset) rsp <= rsp_o;
        else if(pr_reset) rsp <= ras_sp;                // (cyc: wrong-path pushes / pops undone - the pointer)
        if(pr_reset || c_miss) c_v <= 1'b0; else c_v <= rd_go;
        if(rd_go) begin c_a <= fp; c_pa <= pg ? cp_pa : fp[31:12]; c_n <= f_n; c_tk <= f_tk; c_tgt <= fp_nx; c_cd <= ic_cd; end
        case(f_st)
        F_RUN:  if(c_miss && ~pr_reset) begin f_st <= F_FILL; f_rq <= 1'b1; c_dead <= 1'b0; end
                else if(inv_rd) f_st <= F_INV;
        F_FILL: begin if(pr_reset) c_dead <= 1'b1; if(fill_dn) f_st <= F_RUN; else if(inv_fl) f_st <= F_FINV; end
        F_FINV: begin if(pr_reset) c_dead <= 1'b1; f_st <= F_FILL; end   // (the read cannot finish in this cycle)
        default: f_st <= F_RUN;                     // F_INV: the compare / drop
        endcase
    end
end
always @(posedge clk) begin
    if(rd_go) begin fp_o <= fp; gh_o <= gh_f; rsp_o <= rsp; end
    if(c_v) begin m_a <= c_a; m_pa <= c_pa; m_n <= c_n; m_tk <= c_tk; m_teip <= c_teip; m_cd <= c_cd; end
end
wire         f_push = f_acc && f_tk && f_btyp == 2'd2;
// (90 MHz) the slot and data select without C's miss (iq_rd -> icache compare -> c_miss -> f_acc was on rw_d):
// rw_v is still exact; F's call prediction whose read a miss cancels, in the cycle D2 pushes, drops D2's push (as
// F's own push does; the stack is a prediction)
wire         f_psel = rd_go && f_tk && f_btyp == 2'd2;
always @(posedge clk or negedge rst_n) if(!rst_n) rw_v <= 1'b0; else rw_v <= f_push || ras_push;
always @(posedge clk) begin
    rw_a <= f_psel ? rsp : ras_sp - 3'd1;
    rw_d <= f_psel ? f_ret : cs_base + ras_eip;
    if(rw_v) ras[rw_a] <= rw_d;
end
assign readcode_do      = f_rq;
assign readcode_address = { m_pa, m_a[11:4], 4'h0 };
// (sys100 I1) the compare stage's index and tag, one register for both users, loaded with the read: a fetch's (c_a / c_pa's
// values) or the queued invalidation's (it was iq[iq_rd] -> tag compare -> hit -> f_acc / the fetch FIFO in F_INV, -0.29
// at 100 MHz). Loaded on rd_go, not f_acc: after a read a miss cancelled neither c_v nor iq_pop is up, it is not used.
wire [27:0]  iq_hd = iq[iq_rd];
reg  [27:0]  cx;                            // { tag, index }
always @(posedge clk)
    if(inv_rd || inv_fl) cx <= iq_hd;
    else if(rd_go)       cx <= { pg ? cp_pa : fp[31:12], fp[11:4] };
// synthesis translate_off
always @(posedge clk) if(rst_n && ((c_v && ~pr_reset && cx !== { c_pa, c_a[11:4] }) || (iq_pop && cx !== iq_hd)))
    $display("[c3] ERROR %0t icache compare address %h (c_v %b iq_pop %b)", $time, cx, c_v, iq_pop);
// synthesis translate_on
c3_icache icache(.clk(clk), .rst_n(rst_n), .rd(rd_go || inv_rd || inv_fl), .ridx((inv_rd || inv_fl) ? iq_hd[7:0] : fp[11:4]),
                 .cidx(cx[7:0]), .ctag(cx[27:8]),
                 .touch(c_push), .hit(ic_hit), .line(ic_line), .inv(iq_pop),
                 .fill(fill_dn && ~m_cd), .fidx(m_a[11:4]), .ftag(m_pa), .fline(bus_line),
                 .clr(iq_flush && f_idle && ~ic_clr_done), .busy(ic_busy), .clr_done(ic_clr_done));
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) iq_flush <= 1'b0;
    else if(cache_inv) iq_flush <= 1'b1;
    else if(ic_clr_done) iq_flush <= 1'b0;
end
// the fetch FIFO
reg  [171:0] pq [0:7];
reg  [2:0]   pq_rd, pq_wr;
wire         pq_pop  = pf_accept;
wire         pq_push = (c_push || (fill_dn && ~c_dead && ~pr_reset) || l_push || t_push) && ~pr_reset;
wire [31:0]  c_teip  = c_tgt - cs_base;
wire [171:0] pq_wd   = l_push ? { 2'd1, 170'd0 } : t_push ? { 2'd2, 170'd0 } :
                       fill_dn ? { 2'd0, m_tk, m_teip, m_a[3:0], m_n, bus_line } : { 2'd0, c_tk, c_teip, c_a[3:0], c_n, ic_line };
assign pf_data  = pq[pq_rd];
assign pf_empty = pq_n == 4'd0;
// (sys100 M4) written whenever there is room, pushed or not (the icache's compare was the write enable of 172 bits, -0.59
// at 100 MHz): the entry at pq_wr counts only once pq_wr / pq_n move
always @(posedge clk) if(~pq_n[3]) pq[pq_wr] <= pq_wd;
// synthesis translate_off
always @(posedge clk) if(rst_n && pq_push && pq_n[3]) $display("[c3] ERROR %0t the fetch FIFO overflows", $time);
// synthesis translate_on
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin pq_rd <= 3'd0; pq_wr <= 3'd0; pq_n <= 4'd0; end
    else if(pr_reset) begin pq_rd <= 3'd0; pq_wr <= 3'd0; pq_n <= 4'd0; end
    else begin
        if(pq_push) pq_wr <= pq_wr + 3'd1;
        if(pq_pop)  pq_rd <= pq_rd + 3'd1;
        pq_n <= pq_n + { 3'd0, pq_push } - { 3'd0, pq_pop };
    end
end
// BTB training
always @(posedge clk or negedge rst_n)
    if(!rst_n) t1_v <= 1'b0;
    else begin
        t1_v <= bt_v; t1_tk <= bt_tk; t1_typ <= bt_typ;
        t1_lin <= cs_base + bt_nxt + 32'hFFFFFFFF;     // the jump's last byte
        t1_tgt <= cs_base + bt_tgt;
    end
wire         bt_hit = |bt_h;
// the way written: the hit one; else the first invalid one; else two bits of an LFSR stepped at every allocation
// (pseudo-random: a loop with more jumps in a line than ways keeps some of them)
reg  [7:0]   bt_lf;
wire [1:0]   bt_rr = bt_lf[1:0];
wire [3:0]   bt_iv  = ~bt_vl;
wire [3:0]   bt_if  = bt_iv & ~(bt_iv - 4'd1);       // the first invalid way
assign       bt_ws  = bt_hit ? bt_h : bt_iv != 4'd0 ? bt_if : (4'd1 << bt_rr);
wire [1:0]   bt_ctr = ({2{bt_h[0]}} & bt_ew[0][1:0]) | ({2{bt_h[1]}} & bt_ew[1][1:0]) | ({2{bt_h[2]}} & bt_ew[2][1:0]) | ({2{bt_h[3]}} & bt_ew[3][1:0]);
wire [1:0]   bt_nc  = t1_tk ? (bt_hit ? (bt_ctr == 2'd3 ? 2'd3 : bt_ctr + 2'd1) : 2'd2) : (bt_ctr == 2'd0 ? 2'd0 : bt_ctr - 2'd1);
assign       bt_we  = t1_v && (t1_tk || bt_hit);
assign       bt_wd  = { t1_lin[22:10], t1_lin[3:0], t1_typ, bt_nc, t1_tgt };
// (cyc) a bad prediction: the sets of the restart's line and the next one (an instruction spans at most two lines; the
// entry that marked a byte inside it is in one of them) are invalidated the cycle after (the index registered)
reg          bi_v;
reg  [5:0]   bi_i;
always @(posedge clk) begin bi_v <= rst_n && bt_clr; bi_i <= r_lin[9:4]; end
// (sys100 M3) the next line's set first (F may already be reading the first one), then the restart's own
reg          bi_v1;
reg  [5:0]   bi_l;
always @(posedge clk) begin bi_v1 <= rst_n && bi_v; bi_l <= bi_i; end
assign       bc_we = bi_v || bi_v1;
assign       bc_i  = bi_v ? bi_i + 6'd1 : bi_l;
always @(posedge clk) begin t2_we <= rst_n && bt_we; t2_tk <= t1_tk; t2_ws <= bt_ws; t2_i <= bt_i; t2_wd <= bt_wd; end
always @(posedge clk or negedge rst_n)
    if(!rst_n) bt_lf <= 8'h5A;
    else if(bt_we && ~bt_hit) bt_lf <= { bt_lf[6:0], bt_lf[7] ^ bt_lf[5] ^ bt_lf[4] ^ bt_lf[3] };
// synthesis translate_off
integer      bt_nn;
initial bt_nn = 0;
always @(posedge clk) if(rst_n && bt_we) bt_nn = bt_nn + 1;
// synthesis translate_on


//==============================================================================================================
// bus master: one transaction at a time; the write buffer first, then the engine's reads, then code reads
//==============================================================================================================
reg          rc_held, rc_trig, eb_trig;
reg  [31:0]  rc_addr;
wire         b_rc_do   = readcode_do || rc_held;
wire [31:0]  b_rc_addr = readcode_do ? readcode_address : rc_addr;
localparam [1:0] B_IDLE = 2'd0, B_WRITE = 2'd1, B_READ = 2'd2, B_CODE = 2'd3;
reg  [1:0]   b_state;
reg  [1:0]   b_cnt, b_i;
reg  [31:0]  wd1;
reg  [3:0]   be1;
wire         b_wend   = b_state == B_WRITE && ~avm_waitrequest && b_cnt == 2'd0;   // a write's last beat goes now
assign wb_pop         = (b_state == B_IDLE || b_wend) && wb_n != 4'd0;               // (writes back to back)
assign eb_done        = eb_trig;
assign readcode_done  = rc_trig;
// (line) this request's line: it was accepted (avm_read is down), a 4-dword read (b_lr), and its line was not taken yet
reg          b_early, b_lr;
wire         line_go  = avm_line_v && ~avm_read && ~b_early && (b_state == B_CODE || (b_state == B_READ && b_lr));
assign readcode_partial_done = b_state == B_CODE && avm_readdatavalid && b_cnt != 2'd3;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin rc_held <= 1'b0; rc_addr <= 32'd0; end
    else begin
        if(readcode_do && ~readcode_done) begin rc_held <= 1'b1; rc_addr <= readcode_address; end
        else if(readcode_done) rc_held <= 1'b0;
    end
end
// (gate) a code line read must not overtake a committed store to its page that is not in the write buffer yet (still
// in the store queue, or between it and the buffer): the line would be the old bytes. cfilt / smc_hold cover only
// pages code was read from before; `spend` (the pages of the stores committed since the queue and the write path
// were last empty; 32 entries, cfilt's hash folded) holds a code read back until those stores are in the write buffer, which the bus
// writes first. (Found by the C3_JITTER lockstep gate: a store into a fresh code page, the jump there while the
// store waited for c3_mem.)
function [4:0] sp_h(input [7:0] h); sp_h = h[4:0] ^ { 2'd0, h[7:5] }; endfunction
reg  [31:0]  spend;
wire [7:0]   rc_h   = b_rc_addr[19:12] ^ b_rc_addr[27:20];
wire         rc_go  = b_rc_do && ~rc_trig && ~spend[sp_h(rc_h)];
assign       rc_sblk = rc_held && ~rc_trig && b_state != B_CODE && spend[sp_h(rc_h)];   // (not on the bus: no done for 4+ cycles)
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) spend <= 32'd0;
    else if(st_push) spend <= spend | (32'd1 << sp_h(st_pg[7:0] ^ st_pg[15:8])) | (32'd1 << sp_h(st_pg2[7:0] ^ st_pg2[15:8]));
    else if(sq_empty && k_idle && ~wb_push) spend <= 32'd0;
end
// (sys100 I3) the page's bit from a registered index, set in every cycle the code read is asked for (from f_rq, the first
// cycle the bus can take it, until it is done): never later than the bus read's own cycle, where the bit was set before
// (c_pa -> hash -> 256 enables, -0.3 at 100 MHz). Every cycle: a cache_inv in between clears the filter. c_pa holds
// from the miss to the end of the fill.
reg  [7:0]   rc_hq;
// (sys100 V2) an entry's second dword, taken the clock after the entry from a copy of the buffer's head (the bus's grant ->
// waitrequest was the enable of these 36 bits)
reg          b_tk, b_tkq;
reg  [35:0]  wb_hq;
always @(posedge clk) wb_hq <= { wb_head[67:64], wb_head[31:0] };
wire [31:0]  wd1_n = b_tkq ? wb_hq[31:0] : wd1;
wire [3:0]   be1_n = b_tkq ? wb_hq[35:32] : be1;
always @(posedge clk) if(c_v) rc_hq <= c_pa[7:0] ^ c_pa[15:8];      // (N1: the missed line's, until the next compare)
always @(posedge clk) if(f_rq || rc_held) cfilt[rc_hq] <= 1'b1;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        b_state <= B_IDLE; b_cnt <= 2'd0; b_i <= 2'd0; bus0 <= 32'd0; bus1 <= 32'd0; bus2 <= 32'd0; bus3 <= 32'd0; bus_code <= 32'd0;
        rc_trig <= 1'b0; eb_trig <= 1'b0; b_early <= 1'b0; wd1 <= 32'd0; be1 <= 4'd0; b_tkq <= 1'b0;
        avm_address <= 32'd0; avm_writedata <= 32'd0; avm_byteenable <= 4'd0; avm_burstcount <= 3'd0; avm_write <= 1'b0; avm_read <= 1'b0;
    end
    else begin
        eb_trig <= 1'b0; rc_trig <= 1'b0; b_tk = 1'b0;
        case(b_state)
        B_IDLE: begin
            if(wb_n != 4'd0) begin             // { dword address, two, be0, be1, d0, d1 }
                avm_address <= { wb_head[102:73], 2'd0 }; avm_byteenable <= wb_head[71:68];
                avm_writedata <= wb_head[63:32]; b_tk = 1'b1;
                avm_burstcount <= wb_head[72] ? 3'd2 : 3'd1; b_cnt <= wb_head[72] ? 2'd1 : 2'd0;
                avm_write <= 1'b1; b_state <= B_WRITE;
            end
            else if(eb_req && ~eb_trig) begin
                avm_address <= eb_line ? { e_a[31:4], 4'd0 } : { e_a[31:2], 2'd0 }; avm_byteenable <= eb_line ? 4'hF : eb_be;  // (vga)
                avm_burstcount <= eb_cnt; b_cnt <= eb_cnt[1:0] - 2'd1; b_i <= 2'd0; b_lr <= eb_line;
                avm_read <= 1'b1; b_state <= B_READ;
            end
            else begin                              // (sys100 G7) the code read's address without rc_go: nothing reads it without avm_read
                avm_address <= { b_rc_addr[31:2], 2'd0 }; avm_byteenable <= 4'hF; avm_burstcount <= 3'd4;
                if(rc_go) begin avm_read <= 1'b1; b_cnt <= 2'd3; b_state <= B_CODE; end
            end
        end
        B_WRITE: if(~avm_waitrequest) begin
            if(b_cnt == 2'd0 && wb_n != 4'd0) begin   // the next entry right away
                avm_address <= { wb_head[102:73], 2'd0 }; avm_byteenable <= wb_head[71:68];
                avm_writedata <= wb_head[63:32]; b_tk = 1'b1;
                avm_burstcount <= wb_head[72] ? 3'd2 : 3'd1; b_cnt <= wb_head[72] ? 2'd1 : 2'd0;
            end
            else if(b_cnt == 2'd0) begin avm_write <= 1'b0; b_state <= B_IDLE; end
            else begin avm_writedata <= wd1_n; avm_byteenable <= be1_n; b_cnt <= b_cnt - 2'd1; end
        end
        B_READ: begin
            if(avm_readdatavalid) begin
                case(b_i)
                2'd0: bus0 <= avm_readdata;
                2'd1: bus1 <= avm_readdata;
                2'd2: bus2 <= avm_readdata;
                default: bus3 <= avm_readdata;
                endcase
                b_i <= b_i + 2'd1; b_cnt <= b_cnt - 2'd1;
                if(b_cnt == 2'd0) begin eb_trig <= ~b_early; b_state <= B_IDLE; end
            end
            if(~avm_waitrequest) avm_read <= 1'b0;
        end
        default: begin                          // B_CODE
            if(avm_readdatavalid) begin
                bus_code <= avm_readdata;
                case(b_cnt)
                2'd3: bus0 <= avm_readdata;
                2'd2: bus1 <= avm_readdata;
                2'd1: bus2 <= avm_readdata;
                default: bus3 <= avm_readdata;
                endcase
                b_cnt <= b_cnt - 2'd1;
                if(b_cnt == 2'd0) begin rc_trig <= ~b_early; b_state <= B_IDLE; end
            end
            if(~avm_waitrequest) avm_read <= 1'b0;
        end
        endcase
        b_tkq <= b_tk; wd1 <= wd1_n; be1 <= be1_n;
        // (line) the whole line at once: the request is done now; the beats still come and write the same bytes again
        if(b_state == B_IDLE) b_early <= 1'b0;
        else if(line_go) begin
            { bus3, bus2, bus1, bus0 } <= avm_line; b_early <= 1'b1;
            if(b_state == B_READ) eb_trig <= 1'b1; else rc_trig <= 1'b1;
        end
    end
end

`ifdef DEBUG_SNAP
// (snapshot) registered copies for c3_dbg (frozen there): dword 62 fetch / iq / bus, 63 spend, 64 engine / walk / port
reg lp_s = 1'b0, tp_s = 1'b0;               // a limit / page marker pushed since the last restart
always @(posedge clk) if(pr_reset) begin lp_s <= 1'b0; tp_s <= 1'b0; end
                      else begin if(l_push) lp_s <= 1'b1; if(t_push) tp_s <= 1'b1; end
always @(posedge clk)
    dg_mst <= { k_st, e_st, eng, ini, s_v, r_v, rp_v, r_bad, acc, wk_done, wk_flt, wk_ed, c_dead, avm_read, avm_write,
                avm_waitrequest, f_ll[32], ct_miss, ct_good_r, cp_v, pq[pq_rd][171:170], lp_s, tp_s, f_past, f_atl,
                spend,
                f_st, c_v, ic_busy, f_on, smc_hold, ws_v, cp_ok, ct_v, iq_flush, iq_n, pq_n, rc_held, rc_trig, eb_trig, eb_req,
                b_state, wb_n, inv_fl, f_idle, 2'd0 };
always @(posedge clk) dg_fx <= { f_ll[31:0], fp };
`endif
// synthesis translate_off
reg [1:0] eq_ckn = 2'd0;                    // (the early compares are checked from the third cycle after reset)
wire      eq_ck = eq_ckn == 2'd3;
always @(posedge clk) if(!rst_n) eq_ckn <= 2'd0; else if(!eq_ck) eq_ckn <= eq_ckn + 2'd1;
reg [19:0] pgw_pg = 20'hFFFFF, pgw_st = 20'hFFFFF;
reg        pgw_on = 1'b0;
reg [31:0] pgw_t;
initial begin
    if($value$plusargs("c3pgpage=%h", pgw_t)) begin pgw_pg = pgw_t[31:12]; pgw_on = 1'b1; end
    if($value$plusargs("c3pgst=%h", pgw_t)) begin pgw_st = pgw_t[31:12]; pgw_on = 1'b1; end
end
always @(posedge clk) if(rst_n) begin
    if(b_early && avm_readdatavalid && b_state != B_IDLE && avm_readdata !== bus_line[32 * (b_state == B_READ ? b_i : 2'd3 - b_cnt) +: 32])
        $display("[c3] ERROR %0t line beat %h differs", $time, avm_readdata);
    if(rd_go && (inv_rd || inv_fl)) $display("[c3] ERROR %0t icache port used twice", $time);
    if(wb_push && iq_n == 4'd8) $display("[c3] ERROR %0t icache invalidation queue: a store with 8 entries", $time);
    if((f_rq || rc_held) && ~rc_trig && rc_hq !== rc_h) $display("[c3] ERROR %0t code filter index %h != %h", $time, rc_hq, rc_h);
    if(iq_push && iq_n == 4'd8 && ~iq_pop) $display("[c3] ERROR %0t icache invalidation queue overflow", $time);
    if(eq_ck && (eq_r !== (r_a[11:4] == s_idx) || eq_2 !== (w2_idx == s_idx)))
        $display("[c3] ERROR %0t early index compares %b%b != %b%b", $time, eq_r, eq_2, r_a[11:4] == s_idx, w2_idx == s_idx);
    // (90 MHz) the TLB look-up's load address / rmw / sys are the request's for every load the port takes
    if(take && ~wr && ~(e_st == E_INJ || e_st == E_TLB || k_st != K_IDLE) && (tla !== addr || trmw !== rmw || tsys !== sys))
        $display("[c3] ERROR %0t TLB look-up %h/%b/%b != request %h/%b/%b", $time, tla, trmw, tsys, addr, rmw, sys);
    if($test$plusargs("c3mem")) begin
        if(r_bad) $display("[c3 mem] %0t engine: %s %h (pa %h) l %0d (one %b uc %b)", $time, r_wr ? "ST" : "LD", r_a, r_pg, r_l, r_one, r_uc);
        if(e_done) $display("[c3 mem] %0t engine done %h slow %b", $time, e_res, e_slow);
        if(eng || rp_v) $display("[c3 mem] %0t st %0d rp %b/%b %h dead %b flush %b s %b r %b", $time, e_st, rp_v, rp_wr, rp_a, e_dead, flush, s_v, r_v);
        if(e_st == E_INJ) $display("[c3 mem] %0t replay %s %h", $time, rp_wr ? "ST" : "LD", rp_a);
        if(s_v && ~s_wr && s_slw) $display("[c3 mem] %0t load %h: translation not good -> slow", $time, s_a);
    end
    if($test$plusargs("c3sp") && (rc_sblk || iq_push || inv_fl))
        $display("[c3 sp] %0t sblk %b rc %h iq_n %0d push %b inv_fl %b f_st %0d sq_empty %b k_idle %b wb_n %0d acc %b spend %h", $time,
                 rc_sblk, b_rc_addr, iq_n, iq_push, inv_fl, f_st, sq_empty, k_idle, wb_n, acc, spend);
    if($test$plusargs("c3if")) $display("[c3 if] %0t fp %h on %b st %0d rd %b c_v %b hit %b miss %b pq %0d busy %b past %b ll %h tk %b nx %h rs %b smc_hold %b ws_v %b ws_blk %b wl_go %b wl_sel %b st_push %b",
        $time, fp, f_on, f_st, rd_go, c_v, ic_hit, c_miss, pq_n, ic_busy, f_past, f_ll, f_tk, fp_nx, pr_reset, smc_hold, ws_v, ws_blk, wl_go, wl_sel, st_push);
    // +c3pgpage=LINEAR (hex): walks / fills of that page, every TLB flush, INVLPGs of its set; +c3pgst=LINEAR (hex):
    // stores (E -> W) into the 4 KB page holding that address (the w95diff PTE A-bit study)
    if(pgw_on) begin
        if(k_st == K_IDLE && wk_req && ~wk_done && (wk_code ? cm_lin[31:12] : wk_lin[31:12]) == pgw_pg)
            $display("[c3 pgw] %0t walk %h (%s)", $time, wk_code ? cm_lin : wk_lin, wk_code ? "code" : wk_wr ? "write" : "read");
        if(tw_we && tw_set == pgw_pg[4:0]) $display("[c3 pgw] %0t TLB fill set %0d way %b: %h (pte %h)", $time, tw_set, tw_way, tw_d, k_pte);
        if(tlb_flush) $display("[c3 pgw] %0t TLB flush", $time);
        if(tlb_inv && tlb_inv_a[16:12] == pgw_pg[4:0]) $display("[c3 pgw] %0t INVLPG %h (the set)", $time, tlb_inv_a);
        if(wl_go && wl_sel && wl_lin[31:12] == pgw_st) $display("[c3 pgw] %0t store %h len %0d", $time, wl_lin, wl_len);
    end
    if($test$plusargs("c3pg")) begin
        if(k_st == K_IDLE && wk_req && ~wk_done) $display("[c3 pg] %0t walk %h (%s%s%s)", $time, wk_code ? cm_lin : wk_lin, wk_code ? "code" : wk_wr ? "write" : "read", wk_two ? ", two pages" : "", cpl3 ? ", user" : "");
        if(wk_done) $display("[c3 pg] %0t walk done: fault %b cr2 %h err %b pa %h pa2 %h (pde %h pte %h)", $time, wk_flt, wk_cr2, wk_err, wk_pa, wk_pa2, k_pde, k_pte);
        if(tw_we) $display("[c3 pg] %0t TLB fill set %0d way %b: %h", $time, tw_set, tw_way, tw_d);
        if(tlb_flush) $display("[c3 pg] %0t TLB flush", $time);
        if(tlb_inv) $display("[c3 pg] %0t INVLPG %h", $time, tlb_inv_a);
        if(ct_v && ~pr_reset) $display("[c3 pg] %0t code page %h: %s %h", $time, pf_linear, ct_good_r ? "hit" : "miss (marker)", ct_pg_r);
        if(smc_rs) $display("[c3 pg] %0t self-modifying code restart", $time);
        if(iq_push) $display("[c3 pg] %0t icache invalidation %h", $time, { wb_ia, 2'b00 });
    end
end
// synthesis translate_on
wire _unused = &{ 1'b0, cr0[29], cr3[11:0], 1'b0 };
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) e_got loaded shifted, the old way; at E_NEXT of a load it equals the new selection
reg [63:0] e_got_o;
integer t85_n = 0;
always @(posedge clk) begin
    if (e_st == E_CMP) e_got_o <= e_line >> { e_o, 3'b000 };
    if (e_st == E_FILL && eb_done) e_got_o <= bus_line >> { e_o, 3'b000 };
    if (e_st == E_UNC && eb_done) e_got_o <= { 32'd0, bus_line[95:0] } >> { e_a[1:0], 3'b000 };
    if (rst_n && e_st == E_NEXT && ~e_wr && e_got !== e_got_o && t85_n < 20) begin
        t85_n = t85_n + 1;
        $display("[t85] ERROR c3_mem e_got %h, old %h at %0t", e_got, e_got_o, $time);
    end
end
// synthesis translate_on
`endif
`ifdef T85_SHADOW
// synthesis translate_off
// (shadow compare) the code look-up the old way: port 2's entries (the TLB itself) at fp, when the fetch looks up
reg  [3:0]  c2_o, h2_o;
reg  [19:0] pg2_o;
reg         uc2_o;
wire [38:0] te2_o [0:3];
assign te2_o[0] = tlbw[0].tm[fp[16:12]];
assign te2_o[1] = tlbw[1].tm[fp[16:12]];
assign te2_o[2] = tlbw[2].tm[fp[16:12]];
assign te2_o[3] = tlbw[3].tm[fp[16:12]];
integer t85_w, t85_n2 = 0;
always @(*) begin
    pg2_o = 20'd0; uc2_o = 1'b0;
    for(t85_w = 0; t85_w < 4; t85_w = t85_w + 1) begin
        h2_o[t85_w] = tv[t85_w][fp[16:12]] && te2_o[t85_w][38:24] == fp[31:17];
        c2_o[t85_w] = h2_o[t85_w] && rok(te2_o[t85_w], cpl3);
        if(h2_o[t85_w]) begin pg2_o = pg2_o | te2_o[t85_w][23:4]; uc2_o = uc2_o | te2_o[t85_w][0]; end
    end
end
always @(negedge clk) if(rst_n && ct_want && ~wl_sel && (ct_good !== |c2_o || pgc !== pg2_o || ucc !== uc2_o ||
                                                        hc !== h2_o) && t85_n2 < 20) begin
    t85_n2 = t85_n2 + 1;
    $display("[t85] ERROR c3_mem code TLB port: good %b / %b, pg %h / %h, uc %b / %b (fp %h) at %0t", ct_good, |c2_o,
             pgc, pg2_o, ucc, uc2_o, fp, $time);
end
// synthesis translate_on
`endif
endmodule
