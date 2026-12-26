// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_dmem: stages A2 and M of core 3 and the store queue (docs/CORE3_PIPELINE.md sections 6, 7).
//
// The memory unit's pipe (cpu_mpipe, through cpu_memory's mp_* port) takes one request a cycle; its `acc` comes
// from its registers. Who uses the port is decided from registers at the start of the cycle:
//   1. M, re-issuing a load that waited for an older store (sel_m),
//   2. the store queue's head, once the pipe's look-ahead verdict is for it (sel_d: the queue drains),
//   3. A2's load (sel_a): accepted in the cycle A2 advances - the pipe pre-reads the dcache set (A2), checks the
//      tags against the TLB's page and returns the data the next cycle (M).
// Results come back in request order; each load in M / E with a result outstanding is `pend`, and the result goes
// to the oldest (E before M). A result is used (`use`) or dropped: a load answered from the store queue, or one
// that overlapped an older store not yet written, ignores the pipe's (stale) answer.
//
// Store-queue check (A2, verdict registered into M): the load's page offset against the older stores - in M and E
// (data not known yet: any overlap waits), in W and in the queue (exact address and size: the data is forwarded;
// another overlap waits). Overlap is checked on dwords (bits 11:2) and byte masks, so a dword's neighbours do not
// conflict. A waiting load holds in M; its check is repeated there (registered) until the store has gone to the
// pipe, then it is re-issued from M (or forwarded). Loads of more than 4 bytes (descriptors, LGDT) wait for every
// older store.
// Stores: W commits a store into the queue (4 entries, oldest first) and moves on; the queue drains into the pipe
// in order. (Step 3: an entry holds the store's physical page(s), translated at W - the pipe takes it physical; the
// overlap checks stay on linear page offsets.) A load's answer may say `slow` (its translation was not good): kept
// with the load to W (me_slow -> E -> W), whether its data is used or not. The pipe decides a store from a TLB look-ahead registered a cycle earlier (`la`): the entry after the
// head is shown there while the head is being taken, so the queue drains one store a cycle.
`include "c3_defs.vh"

// overlap / forwarding check of one load against the older stores (combinational)
module c3_sqchk(
    input       [31:0]  lin,
    input       [3:0]   len,
    input               big,
    input       [9:0]   ld_d,
    input       [7:0]   ld_m,
    input               c0v,                // younger than W: overlap = wait
    input       [37:0]  c0,                 // { D, D + 1, D - 1, mask }
    input               c1v,
    input       [37:0]  c1,
    input               wv,                 // W's store
    input       [37:0]  wc,
    input       [31:0]  wlin,
    input       [2:0]   wlen,
    input       [31:0]  wdat,
    input               wok,                // (step 5) W's store data is valid (an x87 piece: not until the FPU sent it)
    input       [3:0]   qv,                 // the queue, entry 0 oldest
    input       [3:0]   qok,                // (step 5) ... entries whose data is there (an x87 piece's may come later)
    input       [151:0] qc,
    input       [127:0] qlin,
    input       [11:0]  qlen,
    input       [127:0] qdat,
    output              conflict,
    output              fwd,
    output      [31:0]  fdata,
    output              any,                // (vga) any older store at all
    output              touch               // (merge) conflict || fwd: an older store overlaps (no address compare)
);
function ov(input [37:0] s);
    ov = (ld_d == s[37:28] && |(ld_m & s[7:0])) || (ld_d == s[27:18] && |(ld_m[3:0] & s[7:4])) ||
         (ld_d == s[17:8] && |(ld_m[7:4] & s[3:0]));
endfunction
// (cyc) a store gives the load its data when it is the same address and size, or (both within one dword) its bytes
// cover the load's: the data shifted down by the difference of the offsets
function cov(input [31:0] sl, input [7:0] sm);
    cov = sl[31:2] == lin[31:2] && sm[7:4] == 4'd0 && ld_m[7:4] == 4'd0 && (ld_m[3:0] & ~sm[3:0]) == 4'd0;
endfunction
function [31:0] shd(input [31:0] d, input [1:0] so);
    shd = d >> { lin[1:0] - so, 3'b000 };
endfunction
wire        c0o = c0v && ov(c0), c1o = c1v && ov(c1);
wire        wo  = wv && ov(wc);
// (merge cyc + step 5) neither the exact nor the covering case from an x87 piece whose data has not come (wok / qok)
wire        wex = wok && ((lin == wlin && len == { 1'b0, wlen }) || cov(wlin, wc[7:0]));
wire [3:0]  qo, qx;
wire [31:0] qsd [0:3];
genvar g;
generate for(g = 0; g < 4; g = g + 1) begin : qe
    assign qo[g]  = qv[g] && ov(qc[g*38 +: 38]);
    assign qx[g]  = qok[g] && ((lin == qlin[g*32 +: 32] && len == { 1'b0, qlen[g*3 +: 3] }) || cov(qlin[g*32 +: 32], qc[g*38 +: 8]));
    assign qsd[g] = shd(qdat[g*32 +: 32], qlin[g*32 +: 2]);
end endgenerate
// the youngest overlapping queue entry
wire        qany = |qo;
wire        qyex = qo[3] ? qx[3] : qo[2] ? qx[2] : qo[1] ? qx[1] : qx[0];
wire [31:0] qyd  = qo[3] ? qsd[3] : qo[2] ? qsd[2] : qo[1] ? qsd[1] : qsd[0];
wire        anyst = c0v || c1v || wv || qv != 4'd0;
assign conflict = big ? anyst : (c0o || c1o || (wo ? ~wex : (qany && ~qyex)));
assign fwd      = ~big && ~c0o && ~c1o && (wo ? wex : (qany && qyex));
assign fdata    = wo ? shd(wdat, wlin[1:0]) : qyd;
assign any      = anyst;
assign touch    = big ? anyst : (c0o || c1o || wo || qany);
endmodule

// (seglim) segment limit and type check of data accesses: #SS(0) for SS, else #GP(0) (c3_commit raises it with E's micro-op).
// Three steps, a register between each: A2 the offset again (linear address - segment base, both already there), M the
// compare, E only passes the verdict to W. Limits and rights come from registers one cycle behind the segment registers (a
// segment load holds or restarts the front end, so no later access is as far as A2 then).
//   expand-up:   the last byte's offset > limit; expand-down: the first byte's offset <= limit, or the last one's > the top
//                (FFFFFFFFh with B set, else FFFFh); an offset that wraps past FFFFFFFFh. Limit FFFFFFFFh: never (a 486 leaves
//                the wrap at 4 GB open; core 3 has always let it wrap)
//   type (protected mode, not V86): a null / absent segment; a write to code or read-only data; a read of execute-only code
module c3_seglim(
    input               clk,
    input       [383:0] descs,
    input               pe, vm,
    input               a2_go, a2_v,
    input       [`UW-1:0] a2_u,
    input       [31:0]  a2_lin,
    input               m_go,
    output reg          e_lim, e_lss
);
reg  [31:0] lm [0:5];                       // the limit in bytes
reg  [5:0]  dn, bg, nr, nw;                 // expand-down, B, not readable, not writable
genvar g;
generate for(g = 0; g < 6; g = g + 1) begin : sgr
    wire [63:0] d = descs[g*64 +: 64];
    wire        p = pe && ~vm;
    always @(posedge clk) begin
        // (real mode: the cached limit stays, as on a 486; a segment that was null in protected mode counts as 64 KB; one that
        // was expand-down is not checked - a real-mode load makes it expand-up, and the descriptor here does not show that)
        lm[g] <= (~p && d[47] && ~d[43] && d[42]) ? 32'hFFFFFFFF : (~p && ~d[47]) ? 32'h0000FFFF : d[55] ? { d[51:48], d[15:0], 12'hFFF } : { 12'd0, d[51:48], d[15:0] };
        dn[g] <= p && ~d[43] && d[42]; bg[g] <= d[54];
        nr[g] <= p && (~d[47] || (d[43] && ~d[41]));
        nw[g] <= p && (~d[47] || d[43] || ~d[41]);
    end
end endgenerate
wire [2:0]  sg   = a2_u[`U_SEG];
wire        st   = a2_u[`U_MEM] == `M_ST || a2_u[`U_MEM] == `M_RMW;
wire        ld   = a2_u[`U_MEM] == `M_LD || a2_u[`U_MEM] == `M_RMW;
wire [3:0]  ln4  = a2_u[`U_MLEN] - 4'd1;
wire [2:0]  ln   = ln4[2:0];                // bytes - 1
wire        a_dn = dn[sg];
// expand-up needs the last byte's offset, expand-down the first one's
wire [31:0] a_of;
c3_add3 ofa(.a(a2_lin), .b(~a2_u[`U_SB]), .d(a_dn ? 32'd1 : { 28'd0, { 1'b0, ln } + 4'd1 }), .s(a_of));
reg         m_ck, m_dn, m_bg, m_ty, m_ss;
reg  [2:0]  m_ln;
reg  [31:0] m_of, m_lm;
always @(posedge clk) if(a2_go) begin
    m_ck <= a2_u[`U_SCK] && (st || ld); m_ss <= sg == 3'd2;
    m_ty <= (st && nw[sg]) || (ld && nr[sg]);
    m_dn <= a_dn; m_bg <= bg[sg]; m_lm <= lm[sg]; m_of <= a_of; m_ln <= ln;
end
wire        gt   = m_of > m_lm;
wire        hi1  = &m_of[31:16];
wire        uwr  = m_of[31:3] == 29'd0 && m_of[2:0] < m_ln;                         // the last byte wrapped, not the first
wire        dov  = (&m_of[15:3]) && ({ 1'b0, m_of[2:0] } + { 1'b0, m_ln } > 4'd7);  // the last byte is past xxxxFFFFh
wire        bad  = m_dn ? (~gt || (m_bg ? hi1 && dov : (|m_of[31:16]) || dov)) : (gt || (uwr && ~&m_lm));
always @(posedge clk) if(m_go) begin e_lim <= m_ck && (m_ty || bad); e_lss <= m_ss; end
// synthesis translate_off
always @(posedge clk) if(a2_go && a2_u[`U_SCK] && (st || ld)) begin : chk
    reg [63:0] d;
    d = descs[{ sg, 6'd0 } +: 64];
    if(sg > 3'd5 || a2_u[`U_SB] != { d[63:56], d[39:16] })
        $display("[c3] ERROR %0t segment tag %0d: base %h, the access used %h", $time, sg, { d[63:56], d[39:16] }, a2_u[`U_SB]);
end
integer n_ck = 0;
always @(posedge clk) if(m_go && m_ck) n_ck = n_ck + 1;
final if($test$plusargs("seglim")) $display("[c3 lim] %0d accesses checked", n_ck);
always @(posedge clk) if(m_go && m_ck && (m_ty || bad) && $test$plusargs("seglim"))
    $display("[c3 lim] %0t %s of %h limit %h dn %b ty %b len %0d", $time, m_ss ? "SS" : "GP", m_of, m_lm, m_dn, m_ty, m_ln + 1);
// synthesis translate_on
wire _unused = &{ 1'b0, a2_v, a2_u, 1'b0 };
endmodule

module c3_dmem(
`ifdef DEBUG_SNAP
    output reg  [31:0]  dg_sq,              // (snapshot) the store queue and M
`endif
    input               clk,
    input               rst_n,
    input               flush,
    // A1 -> A2
    input               a1_go,
    input       [`UW-1:0] a1_u,
    input       [31:0]  a1_lin, a1_res, a1_spv, a1_va, a1_vb,
    input               a1_rok,
    // stage control
    input               hold_a2, hold_m,
    input               hold_e, e_vv,       // (cyc) E's hold and valid: M's port request
`ifdef PROFILE_WHY
    output              why_cf,             // (PROFILE_WHY: c3_why)
`endif
    output              own_a2, own_m,
    output reg          a2_v, m_v,
    output      [`SW-1:0] s_a2, s_m,        // forwarding sources (c3_agu)
    // W (operand refresh, its store, the queue push)
    input       [`SW-1:0] s_w,
    input               w_st,               // W holds a store (valid)
    input       [37:0]  w_sc,               // its { D, D+1, D-1, mask }
    input       [31:0]  w_lin, w_sd,
    input               w_sdok,             // (step 5) ... its data is valid (else it is pushed pending: its data comes later)
    input               sq_fill,            // (step 5) data for the oldest pending entry (sq_fskip: it writes nothing)
    input               sq_fskip,
    input       [31:0]  sq_fdat,
    output              sq_pend,            // (step 5) a pending entry is in the queue
    input       [2:0]   w_slen,
    input               sq_push,            // W commits its store
    input       [19:0]  w_spa, w_spa2,      // ... its physical page(s) (W translated it; step 3)
    // E (its store for the checks; a load waiting for its result there)
    input               e_st,
    input               io_ew,              // (vga) E or W holds an OUT
    input       [37:0]  e_sc,
    input               e_wait,
    // M -> E
    output              m_go,
    output reg  [`UW-1:0] m_u,
    output reg  [31:0]  m_lin, m_res, m_spv,
    output reg          m_rok,
    output      [31:0]  me_va, me_vb,
    output reg  [37:0]  m_sc,
    output              me_pend, me_use, me_have,
    output              me_slow,
    output reg          me_fe,              // (step 4) the load takes the store just ahead (in W when the load is in E)
    output reg  [1:0]   me_fsh,             // (cyc) ... the load's offset in the store's data (bytes)
    output reg          me_ff,              // (cyc) ... and W's result is the store's data: E uses it at once (no hold)            // the load's answer: translation not good (W walks, restarts it)
    output      [63:0]  me_data,
    // (seglim) the segments; the verdict for E's micro-op (registers)
    input       [383:0] descs,
    input               pe, vm,
    output              e_lim, e_lss,
    // the store queue
    output reg  [2:0]   sq_n,
    // memory pipe
    output              mp_req,
    output              mp_wr,
    output      [31:0]  mp_addr,
    output      [3:0]   mp_len,
    output      [31:0]  mp_wdata,
    output      [19:0]  mp_pa2,             // a queued store's second physical page
    output              mp_rmw,
    output              mp_sys,
    output      [31:0]  mp_tla,                 // (90 MHz) the TLB look-up's load: as mp_addr / mp_rmw / mp_sys for a
    output              mp_trmw,                // load (M's re-issue or A2's), without the store queue's yield term
    output              mp_tsys,                // (a store from the queue is physical: its TLB result is not used)
    output      [31:0]  mp_la,
    output      [3:0]   mp_la_len,
    output      [31:0]  mp_sa,
    output      [3:0]   mp_sa_len,
    output              mp_ucw,             // (vga) the load has an older store not yet in the pipe (c3_mem: uncached -> slow)
    input               mp_acc,
    input               mp_ld_done,
    input               mp_ld_slow,
    input       [63:0]  mp_ld_data
);
function [7:0] bmask(input [1:0] off, input [3:0] len);
    bmask = (len == 4'd1 ? 8'h01 : len == 4'd2 ? 8'h03 : 8'h0F) << off;
endfunction
function [37:0] scode(input [31:0] lin, input [3:0] len);
    scode = { lin[11:2], lin[11:2] + 10'd1, lin[11:2] - 10'd1, bmask(lin[1:0], len) };
endfunction
// W's value for a register operand: { hit, value }
function [32:0] wv(input [3:0] rr);
    reg hr, hs;
    begin
        hr = s_w[`S_V] && s_w[`S_WR] && s_w[`S_RD] == rr;
        hs = s_w[`S_V] && s_w[`S_SPW] && s_w[`S_SPR] == rr;
        wv = { hr || hs, hr ? s_w[`S_RES] : s_w[`S_SPV] };
    end
endfunction

//==============================================================================================================
// A2
//==============================================================================================================
reg  [`UW-1:0] a2_u;
reg  [31:0] a2_lin, a2_res, a2_spv, a2_va, a2_vb;
reg         a2_rok;
wire        a2_ld  = a2_v && (a2_u[`U_MEM] == `M_LD || a2_u[`U_MEM] == `M_RMW);
wire        a2_sto = a2_v && (a2_u[`U_MEM] == `M_ST || a2_u[`U_MEM] == `M_RMW);
wire [32:0] a2_wa = wv(a2_u[`U_RA]), a2_wb = wv(a2_u[`U_RB]);
// ---- (vga) VGA-window loads: ordered after every older store, never forwarded ----
// A read of the VGA window (A0000-BFFFF) has side effects (planar: a read loads the latches, a write mode 1 write
// stores them; read mode 1 compares), so it must reach the VGA after every older write and must not take a store's
// data (core 2: cpu_mpipe r_fwd). A load whose linear address is in the window (core 2's test; exact with paging off)
// is checked like a `big` one: it conflicts with any older store (M, E, W, the queue, x87 pending entries included)
// and is not forwarded (nor `a2_fe`); while an older store is there it is not issued from A2 at all (it goes to M
// waiting, `a2_nx`), and M issues it once the last older store has gone to the pipe (the pipe keeps request order;
// c3_mem's bus writes the write buffer before a read; c3_cross keeps one ordered channel). The rest of c3_mem's
// uncached memory (E0xxxxxx = the LFB in DDR3, PCD pages) has no read side effects and keeps the normal rules.
// A load that reaches the VGA window through another linear address (paging) is sent with `mp_ucw` = an older
// store is still there: c3_mem answers it `slow` and W restarts it as the oldest micro-op, the queue empty (c3_mem
// s_slw).
function ucl(input [31:0] a); ucl = a[31:17] == 15'h0005; endfunction
wire        a2_ucl = ucl(a2_lin);
reg         m_ucl;
wire        a2_any, m_any;
// (vgaout) ... and after every older OUT (M, E, W): the VGA's registers (read map, mode, bit mask, ...) say what a
// read does - an OUT to 3CE / 3C4 followed by a read of the window (VGA.DRV's save-under, edges) must reach the VGA
// in that order. The load is held as for an older store (M re-checks: m_cf); a load reaching the window through
// paging is sent with mp_ucw (c3_mem: slow, W restarts it as the oldest)
wire        m_out  = m_v && m_u[`U_CLS] == `C_OUT;
wire        a2_io  = m_out || io_ew;
wire        a2_nx  = a2_ucl && (a2_any || a2_io);       // (registers only: A2's address, M / E / W stores, sq_n, OUTs)
// ---- end vga ----
assign s_a2 = { a2_v, a2_u[`U_WR], a2_u[`U_RD], a2_rok, a2_u[`U_SPW], a2_u[`U_SPR], a2_res, a2_spv };

//==============================================================================================================
// the store queue: entries 0 (oldest) - 3
//==============================================================================================================
reg  [31:0] q_lin [0:3];
reg  [31:0] q_dat [0:3];
reg  [2:0]  q_len [0:3];
reg  [37:0] q_sc  [0:3];
reg  [19:0] q_pa  [0:3];
reg  [19:0] q_pa2 [0:3];
wire [3:0]  qv = { sq_n > 3'd3, sq_n > 3'd2, sq_n > 3'd1, sq_n > 3'd0 };
// ---- build step 5: pending entries (an x87 store piece committed before the FPU sent its data) ----
reg  [3:0]  q_pnd, q_dead;                  // waiting for data / filled with "write nothing" (popped without a write)
assign      sq_pend = |q_pnd;
wire [1:0]  q_fi = q_pnd[0] ? 2'd0 : q_pnd[1] ? 2'd1 : q_pnd[2] ? 2'd2 : 2'd3;    // the oldest pending entry
wire        q_dpop = sq_n != 3'd0 && q_dead[0];
// ---- end step 5 ----
wire [151:0] qc_b  = { q_sc[3], q_sc[2], q_sc[1], q_sc[0] };
wire [127:0] ql_b  = { q_lin[3], q_lin[2], q_lin[1], q_lin[0] };
wire [11:0]  qn_b  = { q_len[3], q_len[2], q_len[1], q_len[0] };
wire [127:0] qd_b  = { q_dat[3], q_dat[2], q_dat[1], q_dat[0] };

//==============================================================================================================
// M
//==============================================================================================================
reg         m_pend, m_use, m_have, m_cf, m_ri, m_slow;
reg  [63:0] m_data;
reg  [31:0] m_va, m_vb;
wire        m_ldu  = m_v && (m_u[`U_MEM] == `M_LD || m_u[`U_MEM] == `M_RMW);
wire        m_sto  = m_v && (m_u[`U_MEM] == `M_ST || m_u[`U_MEM] == `M_RMW);
wire [32:0] m_wa = wv(m_u[`U_RA]), m_wb = wv(m_u[`U_RB]);
assign s_m = { m_v, m_u[`U_WR], m_u[`U_RD], m_rok, m_u[`U_SPW], m_u[`U_SPR], m_res, m_spv };

//==============================================================================================================
// the port (decided from registers)
//==============================================================================================================
reg         la_ok;                      // the pipe's look-ahead verdict (registered there) is for the queue's head
// (C3h4) M's re-issue goes only while E moves (m_iss): if E holds - W waiting for the store queue to drain (a walk) -
// a waiting M would keep the port from the queue for ever. m_yld (a cycle M wanted the port and did not issue) gives
// the queue's head the port for the next cycle: the queue drains (every other cycle) while M waits.
reg         m_yld;
// (sys100 P2) a register of its own, set with sq_n / q_pnd / q_dead (it was the start of the port's select, -0.45)
(* keep = "true" *) reg q_rdy;
// synthesis translate_off
always @(posedge clk) if(rst_n && q_rdy !== (sq_n != 3'd0 && ~q_pnd[0] && ~q_dead[0])) $display("[c3] ERROR %0t q_rdy", $time);
// synthesis translate_on
wire        m_yq  = m_yld && q_rdy;
// (sys100 Q4) "M holds a load to issue again" as a register of its own (it was four registers and three levels in front of the
// TLB's read address, -0.26 at 100 MHz)
(* keep = "true" *) reg m_rr;
wire        sel_m = m_rr && ~m_yq;
// synthesis translate_off
always @(posedge clk) if(rst_n && m_rr !== (m_ldu && m_ri && ~m_cf && ~m_pend)) $display("[c3] ERROR %0t m_rr %b", $time, m_rr);
// synthesis translate_on
// (step 4) a load right behind a store to the same address and size (the store in M while the load is in A2): no wait -
// the store is in W when the load is in E, and E takes its data from W's store data register (one cycle there)
// (merge step 4 + 5) not from an x87 store piece: its data comes from the FPU later (pending in the store queue);
// (merge cyc) neither the exact nor the covering case; (merge vga) never for a VGA-window load (`a2_ucl`)
wire        m_nfp = m_u[`U_CLS] != `C_FPU;
wire        a2_fx = a2_ld && m_sto && m_nfp && ~a2_u[`U_BIG] && ~a2_ucl && a2_lin == m_lin && a2_u[`U_MLEN] == m_u[`U_MLEN];
// (cyc) ... or the store's bytes cover the load's within one dword (E shifts W's store data down)
wire [7:0]  a2_lm = bmask(a2_lin[1:0], a2_u[`U_MLEN]);
wire        a2_fc = a2_ld && m_sto && m_nfp && ~a2_u[`U_BIG] && ~a2_ucl && a2_lin[31:2] == m_lin[31:2] && m_sc[7:4] == 4'd0 && a2_lm[7:4] == 4'd0 &&
                    (a2_lm[3:0] & ~m_sc[3:0]) == 4'd0;
wire        a2_fe = a2_fx || a2_fc;
// (cyc) the fast case: a 32-bit MOV / ALU store (its result is its store data: W's result register holds it when the
// load is in E) and a MOV / ALU load (its value goes only to E's operand mux, which takes W's result as a source)
wire        a2_ff = a2_fx && m_u[`U_MLEN] == 4'd4 && m_u[`U_SZ] == 2'd2 && ~m_u[`U_SDB] && ~m_u[`U_RDH] &&
                    (m_u[`U_CLS] == `C_MOV || m_u[`U_CLS] == `C_ALU) && (a2_u[`U_CLS] == `C_MOV || a2_u[`U_CLS] == `C_ALU);
wire        sel_d = ~sel_m && q_rdy;                // (c3_mem takes a store with no look-ahead)
wire        sel_a = ~sel_m && ~sel_d;
wire        la_e1 = sel_d && sq_n >= 3'd2;          // the head is being taken: show the next entry
wire        la_w  = sel_d && sq_n == 3'd1;          // ... the only entry: show W's store (pushed this cycle, if any)
// (cyc: without the stage's own wait for the port - own_a2 / own_m are ~mp_acc here, and c3_mem takes a request
//  only with acc: the same takes, one level less from the hold chain to the port)
// (merge vga) ~a2_nx stays explicit: a VGA-window load with an older store goes to M without a request
wire        a2_iss = sel_a && a2_ld && ~a2_nx && ~(m_v && hold_m) && ~flush;
wire        m_iss  = sel_m && ~(e_vv && hold_e) && ~flush;
wire        sq_pop = (sel_d && mp_acc) || q_dpop;
assign own_a2   = a2_ld && ~a2_nx && ~(sel_a && mp_acc);                 // (vga: ~a2_nx)
`ifdef PROFILE_WHY
assign why_cf   = m_cf;
`endif
assign own_m    = m_ldu && (m_cf || (m_ri && (m_pend || ~mp_acc || m_yq)));
assign mp_req   = sel_d || a2_iss || m_iss;
assign mp_wr    = sel_d;
assign mp_addr  = sel_m ? m_lin : sel_d ? { q_pa[0], q_lin[0][11:0] } : a2_lin;
assign mp_pa2   = q_pa2[0];
assign mp_len   = sel_m ? m_u[`U_MLEN] : sel_d ? { 1'b0, q_len[0] } : a2_u[`U_MLEN];
assign mp_wdata = q_dat[0];
`ifdef CPU586
// (CPU586) a load with SDB (meaningless for a load otherwise) is a write-intent load: CMPXCHG8B's two halves
assign mp_rmw   = sel_m ? (m_u[`U_MEM] == `M_RMW || (m_u[`U_MEM] == `M_LD && m_u[`U_SDB])) :
                          (a2_u[`U_MEM] == `M_RMW || (a2_u[`U_MEM] == `M_LD && a2_u[`U_SDB]));
`else
assign mp_rmw   = sel_m ? m_u[`U_MEM] == `M_RMW : a2_u[`U_MEM] == `M_RMW;
`endif
assign mp_sys   = sel_m ? m_u[`U_SYS] : a2_u[`U_SYS];
// (90 MHz) M's select without m_yq (registers only; with m_yq the queue's store has the port): sq_n stays out of
// the TLB read address (sq_n -> q_rdy -> sel_m -> mp_addr -> TLB LUT RAM -> compare -> t_ok)
wire        sel_m0  = m_rr;
assign mp_tla   = sel_m0 ? m_lin : a2_lin;
`ifdef CPU586
assign mp_trmw  = sel_m0 ? (m_u[`U_MEM] == `M_RMW || (m_u[`U_MEM] == `M_LD && m_u[`U_SDB])) :
                           (a2_u[`U_MEM] == `M_RMW || (a2_u[`U_MEM] == `M_LD && a2_u[`U_SDB]));
`else
assign mp_trmw  = sel_m0 ? m_u[`U_MEM] == `M_RMW : a2_u[`U_MEM] == `M_RMW;
`endif
assign mp_tsys  = sel_m0 ? m_u[`U_SYS] : a2_u[`U_SYS];
assign mp_sa     = q_lin[0];
assign mp_sa_len = { 1'b0, q_len[0] };
assign mp_ucw    = sel_m ? (m_any || io_ew) : (a2_any || a2_io);   // (vga) an older store / (vgaout) OUT is still there
assign mp_la     = (sq_n == 3'd0 || la_w) ? w_lin : la_e1 ? q_lin[1] : q_lin[0];
assign mp_la_len = { 1'b0, (sq_n == 3'd0 || la_w) ? w_slen : la_e1 ? q_len[1] : q_len[0] };

//==============================================================================================================
// checks: A2's load (older stores: M, E, W, queue), M's repeated check (E, W, queue)
//==============================================================================================================
wire        a2_cf, a2_fw, m_rcf, m_rfw, a2_tch;
wire [31:0] a2_fd, m_rfd;
c3_sqchk chk_a2(
    .lin(a2_lin), .len(a2_u[`U_MLEN]), .big(a2_u[`U_BIG] || a2_ucl), .ld_d(a2_lin[11:2]), .ld_m(bmask(a2_lin[1:0], a2_u[`U_MLEN])),
    .c0v(m_sto), .c0(m_sc), .c1v(e_st), .c1(e_sc),
    .wv(w_st), .wc(w_sc), .wlin(w_lin), .wlen(w_slen), .wdat(w_sd), .wok(w_sdok),
    .qv(qv), .qok(~q_pnd), .qc(qc_b), .qlin(ql_b), .qlen(qn_b), .qdat(qd_b),
    .conflict(a2_cf), .fwd(a2_fw), .fdata(a2_fd), .any(a2_any), .touch(a2_tch));
c3_sqchk chk_m(
    .lin(m_lin), .len(m_u[`U_MLEN]), .big(m_u[`U_BIG] || m_ucl), .ld_d(m_lin[11:2]), .ld_m(bmask(m_lin[1:0], m_u[`U_MLEN])),
    .c0v(e_st), .c0(e_sc), .c1v(1'b0), .c1(38'd0),
    .wv(w_st), .wc(w_sc), .wlin(w_lin), .wlen(w_slen), .wdat(w_sd), .wok(w_sdok),
    .qv(qv), .qok(~q_pnd), .qc(qc_b), .qlin(ql_b), .qlen(qn_b), .qdat(qd_b),
    .conflict(m_rcf), .fwd(m_rfw), .fdata(m_rfd), .any(m_any), .touch());

//==============================================================================================================
// stage registers
//==============================================================================================================
wire        a2_go  = a2_v && ~hold_a2 && ~flush;
assign      m_go   = m_v && ~hold_m && ~flush;
wire        m_take = mp_ld_done && m_v && m_pend && ~e_wait;
c3_seglim seglim(.clk(clk), .descs(descs), .pe(pe), .vm(vm), .a2_go(a2_go), .a2_v(a2_v), .a2_u(a2_u), .a2_lin(a2_lin), .m_go(m_go), .e_lim(e_lim), .e_lss(e_lss));
assign me_pend = sel_m ? 1'b1 : (m_pend && ~m_take);
assign me_use  = sel_m ? 1'b1 : m_use;
assign me_have = ~sel_m && (m_have || (m_take && m_use));
// (sys100 P1) the pipe's data is taken in every cycle a load waits for it, not only in the one it comes in (the cache's tag
// compare -> ld_done was the select / enable of 64 bits in M and E, -0.45 at 100 MHz): until then nobody reads it
assign me_data = (m_pend && m_use) ? mp_ld_data : m_data;
assign me_slow = m_take ? mp_ld_slow : m_slow;
assign me_va   = m_wa[32] ? m_wa[31:0] : m_va;
assign me_vb   = m_wb[32] ? m_wb[31:0] : m_vb;

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin me_fe <= 1'b0; me_ff <= 1'b0; a2_v <= 1'b0; m_v <= 1'b0; m_pend <= 1'b0; m_cf <= 1'b0; m_ri <= 1'b0; m_have <= 1'b0; m_use <= 1'b0; m_slow <= 1'b0; m_yld <= 1'b0; end
    else if(flush) begin a2_v <= 1'b0; m_v <= 1'b0; m_pend <= 1'b0; m_cf <= 1'b0; m_ri <= 1'b0; m_have <= 1'b0; m_use <= 1'b0; m_slow <= 1'b0; m_yld <= 1'b0; end
    else begin
        m_yld <= sel_m && ~m_iss;
        if(a1_go) a2_v <= 1'b1; else if(a2_go) a2_v <= 1'b0;
        if(a2_go) begin
            m_v <= 1'b1;
            // (merge timing: m_use from `touch` = conflict || fwd, without the address compares)
            m_pend <= a2_ld && ~a2_nx; m_cf <= a2_ld && (a2_cf || a2_nx) && ~a2_fe; m_ri <= a2_ld && (a2_cf || a2_nx) && ~a2_fe; m_slow <= 1'b0;
            m_use <= a2_ld && ~a2_tch; m_have <= a2_ld && a2_fw; me_fe <= a2_fe; me_ff <= a2_ff; me_fsh <= a2_lin[1:0] - m_lin[1:0];
        end
        else begin
            if(m_go) m_v <= 1'b0;
            if(m_take) begin m_pend <= 1'b0; if(m_use) m_have <= 1'b1; m_slow <= mp_ld_slow; end
            if(m_v && m_cf) begin
                m_cf <= m_rcf || (m_ucl && io_ew);           // (vgaout)
                if(m_rfw) begin m_have <= 1'b1; m_ri <= 1'b0; end      // (fwd excludes conflict: merge timing, ~m_rcf dropped)
            end
        end
    end
end
always @(posedge clk or negedge rst_n)
    if(!rst_n) m_rr <= 1'b0;
    else if(flush || a2_go || m_go) m_rr <= 1'b0;       // (a load that comes into M with m_ri has m_cf as well)
    else m_rr <= m_ldu && m_ri && ~(m_pend && ~m_take) && (m_cf ? ~(m_rcf || (m_ucl && io_ew)) && ~m_rfw : 1'b1);
always @(posedge clk) begin
    if(a1_go) begin
        a2_u <= a1_u; a2_lin <= a1_lin; a2_res <= a1_res; a2_rok <= a1_rok; a2_spv <= a1_spv; a2_va <= a1_va; a2_vb <= a1_vb;
    end
    else begin
        if(a2_wa[32]) a2_va <= a2_wa[31:0];
        if(a2_wb[32]) a2_vb <= a2_wb[31:0];
    end
    if(a2_go) begin
        m_u <= a2_u; m_lin <= a2_lin; m_res <= a2_res; m_rok <= a2_rok; m_spv <= a2_spv;
        m_va <= a2_wa[32] ? a2_wa[31:0] : a2_va; m_vb <= a2_wb[32] ? a2_wb[31:0] : a2_vb;
        m_sc <= scode(a2_lin, a2_u[`U_MLEN]);
        m_ucl <= a2_ucl;                                // (vga)
        m_data <= { 32'd0, a2_fd };
    end
    else begin
        m_va <= me_va; m_vb <= me_vb;
        if(m_pend && m_use) m_data <= mp_ld_data;
        // (sys100 T2) in every clock M waits for an older store, not only when it can be forwarded: m_have says when it is good
        // (the address compares were 64 bits' enable / reset, -0.31 at 100 MHz)
        if(m_v && m_cf) m_data <= { 32'd0, m_rfd };
    end
end

// the store queue
integer i;
wire [2:0]  q_at = sq_n - { 2'd0, sq_pop };          // where a pushed entry goes
always @(posedge clk) begin
    if(sq_pop) for(i = 0; i < 3; i = i + 1) begin
        q_lin[i] <= q_lin[i+1]; q_dat[i] <= q_dat[i+1]; q_len[i] <= q_len[i+1]; q_sc[i] <= q_sc[i+1]; q_pa[i] <= q_pa[i+1]; q_pa2[i] <= q_pa2[i+1];
    end
    if(sq_push) begin
        q_lin[q_at[1:0]] <= w_lin; q_dat[q_at[1:0]] <= w_sd; q_len[q_at[1:0]] <= w_slen; q_sc[q_at[1:0]] <= w_sc;
        q_pa[q_at[1:0]] <= w_spa; q_pa2[q_at[1:0]] <= w_spa2;
    end
    // (step 5) a pending entry's data (it moved down if the head left this cycle)
    if(sq_fill) begin
        q_dat[q_fi - { 1'b0, sq_pop }] <= sq_fdat;
        if(sq_fskip) q_sc[q_fi - { 1'b0, sq_pop }] <= 38'd0;
    end
end
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin q_pnd <= 4'd0; q_dead <= 4'd0; q_rdy <= 1'b0; end
    else begin : qpd
        reg [3:0] p, d;
        p = q_pnd; d = q_dead;
        if(sq_fill) begin p[q_fi] = 1'b0; d[q_fi] = sq_fskip; end
        if(sq_pop) begin p = { 1'b0, p[3:1] }; d = { 1'b0, d[3:1] }; end
        if(sq_push) begin p[q_at[1:0]] = ~w_sdok; d[q_at[1:0]] = 1'b0; end
        q_pnd <= p; q_dead <= d;
        q_rdy <= (sq_push || sq_n > 3'd1 || (sq_n == 3'd1 && ~sq_pop)) && ~p[0] && ~d[0];
    end
end
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin sq_n <= 3'd0; la_ok <= 1'b0; end
    else begin
        sq_n <= sq_n + { 2'd0, sq_push } - { 2'd0, sq_pop };
        la_ok <= sq_n == 3'd0 ? sq_push : sq_pop ? (la_e1 || sq_push) : ~sel_d;
    end
end

`ifdef DEBUG_SNAP
always @(posedge clk)
    dg_sq <= { sq_n, q_pnd, q_dead, m_v, m_pend, m_cf, m_ri, m_use, m_have, m_ldu, m_sto, a2_v, a2_ld, sel_m, sel_d, la_ok, mp_acc,
               e_wait, 6'd0 };
`endif
// synthesis translate_off
always @(posedge clk) if(rst_n) begin
    if(sq_push && sq_n == 3'd4 && ~sq_pop) $display("[c3] ERROR %0t store queue overflow", $time);
    if($test$plusargs("c3mem")) begin
        if(mp_req && mp_acc) $display("[c3 mp] %0t %s a %h l %0d d %h (%s)", $time, mp_wr ? "ST" : "LD", mp_addr, mp_len, mp_wdata,
                                      sel_m ? "M reissue" : sel_d ? "queue" : "A2");
        if(sq_n != 3'd0 || sq_push) $display("[c3 sq] %0t n %0d push %b la_ok %b sel_m %b sel_d %b acc %b la %h", $time, sq_n, sq_push, la_ok, sel_m, sel_d, mp_acc, mp_la);
        if(mp_ld_done) $display("[c3 mp] %0t ld_done %h -> %s", $time, mp_ld_data, e_wait ? "E" : m_take ? (m_use ? "M" : "M (dropped)") : "nobody!");
        if(a2_go && a2_ld) $display("[c3 A2] %0t load %h verdict: conflict %b fwd %b (%h)", $time, a2_lin, a2_cf, a2_fw, a2_fd);
    end
end
// synthesis translate_on
endmodule
