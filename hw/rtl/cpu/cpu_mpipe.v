// cpu_mpipe: the memory pipe (#58 step 2, docs/MEMPIPE.md) - one load or store accepted per cycle, the common
// case completed in the next cycle, everything else through the memory unit's old read / write ports.
//
//   cycle t   (accept)  the request is on the lines; the dcache reads its set (index = address bits 11:4, inside
//                       the page, so the linear address will do); a store is decided here from the TLB lookup of
//                       its (registered, W's) address: st_fast = it will complete without a fault
//   cycle t+1 (check, S) TLB lookup of S's address; load: the dcache's tag compare against the TLB set's pages ->
//                       data, done; store: line merged on a hit, write queued
//
// S is the request being checked, K a one-entry skid register: `acc` comes from registers only, so a request
// accepted in a cycle whose S could not finish lands in K, and moves to S (its set re-read) when S is done. A
// check whose pre-read set is gone (q_ok: a store wrote that set since, or another read used the port) re-reads
// it and checks again a cycle later. The core never re-sends a request.
//
// Order: requests enter in the core's order (a load may enter before an older store: core 2 lets it only when
// their page offsets differ - docs/MEMPIPE.md). A flush drops the loads (younger than anything committed); stores
// come from W at commit and are never dropped. A load whose slow read is under way when flushed completes unseen.
module cpu_mpipe(
    input               clk,
    input               rst_n,
    // core
    input               req,
    input               wr,                 // a store (from W, committing)
    input       [31:0]  addr,               // linear
    input       [3:0]   len,                // bytes: loads 1-8, stores 1-4
    input       [1:0]   cpl,
    input       [31:0]  wdata,
    input               slow_only,          // locked / anything the core wants on the old path
    input               rmw,                // a read-modify-write's load: needs write permission (fast only on a dirty,
                                            // writable TLB entry; else the old path checks it and sets D)
    // the store that will be on the lines (look-ahead): its TLB lookup is registered, so a store is accepted only once
    // the registered verdict is for it (st_match) - the decision reaches the core from a register
    input       [31:0]  la,
    input       [3:0]   la_len,
    input       [1:0]   la_cpl,
    input               la_slow,
    // the store on the lines (a register: W's) - the registered verdict is checked against it, not against addr (which
    // also carries A's load address, register -> adder; compared here it reached acc and the core's advance logic, M1b)
    input       [31:0]  sa,
    input       [3:0]   sa_len,
    input       [1:0]   sa_cpl,
    input               flush,              // drop the loads not yet done
    output              acc,                // a request on the lines this cycle is taken
    output              st_fast,            // (this cycle's store, if req) done at accept: no fault possible, W commits now
    output              ld_done,            // the oldest load's data (in order)
    output      [63:0]  ld_data,
    output              ld_pf,              // the oldest load faulted (the old port's flag stays up until rd_reset)
    output              ld_ac,
    output              st_done,            // a slow store finished
    output              st_pf,
    output              st_ac,
    output              busy,               // anything in the pipe (for serializing instructions)
    output              slow,               // S is on the old ports
    // control registers
    input               cr0_pg,
    input               cr0_wp,
    input               cr0_am,
    input               acflag,
    // TLB
    output      [31:0]  mpl_a,
    input       [79:0]  mpl_pages,
    input       [3:0]   mpl_hits,
    input               mpl_hit, mpl_dirty, mpl_rw, mpl_su, mpl_pcd,
    input       [19:0]  mpl_page,
    output      [31:0]  mpw_a,
    input               mpw_hit, mpw_dirty, mpw_rw, mpw_su,
    output              mp_hold,
    output              mp_hold_c,
    input               tlb_free,
    input               tlb_want,
    // dcache
    output              pre_do,
    output      [7:0]   pre_index,
    output      [3:0]   pre_off,
    output      [79:0]  fast_pages,
    output      [3:0]   fast_hits,
    output              d_ld,
    output              d_st,
    output      [7:0]   d_idx,
    input               d_ld_hit,
    input       [63:0]  d_rdata,
    output      [31:0]  d_st_paddr,
    output      [2:0]   d_st_len,
    output      [31:0]  d_st_data,
    input               d_st_done,
    input               d_qgood,            // the pre-read set is S's and unwritten since
    // the old ports (held until done)
    output              o_read_do,
    output      [31:0]  o_read_address,
    output      [3:0]   o_read_length,
    output      [1:0]   o_read_cpl,
    input               o_read_done,
    input       [63:0]  o_read_data,
    input               o_read_pf,
    input               o_read_ac,
    output              o_write_do,
    output      [31:0]  o_write_address,
    output      [2:0]   o_write_length,
    output      [1:0]   o_write_cpl,
    output      [31:0]  o_write_data,
    input               o_write_done,
    input               o_write_pf,
    input               o_write_ac,
    output              o_rd_reset,         // (to the old read port, with the core's rd_reset)
    output              o_orph              // a flushed load's slow read is still under way (core 3: its walk must not set A / D)
);

//------------------------------------------------------------------------------ request decode (accept cycle)
function one_line(input [31:0] a, input [3:0] l); one_line = { 1'b0, a[3:0] } + { 1'b0, l } <= 5'd16; endfunction
function ac_hit(input [31:0] a, input [3:0] l, input [1:0] c);      // an alignment check would fire (#AC)
    ac_hit = cr0_am && acflag && c == 2'd3 && ((l == 4'd2 && a[0]) || (l == 4'd4 && a[1:0] != 2'b00));
endfunction
// a load in the VGA window (linear A0000-BFFFF: uncached in every mode that uses it - real, V86, DOS extenders) can
// never hit the dcache: like any load known slow at accept, it goes to the old read port as it enters S, without a
// check cycle there (TOPBENCH VidMem: a video -> RAM copy 12 % slower than the old path without this)
wire        r_fast = one_line(addr, len) && ~slow_only && ~ac_hit(addr, len, cpl) && (wr || addr[31:17] != 15'h0005);
// the store look-ahead: TLB lookup of `la`, registered with what it was for
wire        su_w   = la_cpl == 2'd3;
wire        wfault = (su_w && ~mpw_su) || (su_w && mpw_su && ~mpw_rw) || (cr0_wp && ~su_w && ~mpw_rw);
assign      mpw_a  = la;
reg         pw_v, pw_ok;
reg  [31:0] pw_a;
reg  [3:0]  pw_l;
reg  [1:0]  pw_c;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin pw_v <= 1'b0; pw_ok <= 1'b0; pw_a <= 32'd0; pw_l <= 4'd0; pw_c <= 2'd0; end
    else begin
        pw_v <= tlb_free && ~tlb_want; pw_a <= la; pw_l <= la_len; pw_c <= la_cpl;
        pw_ok <= one_line(la, la_len) && ~la_slow && ~ac_hit(la, la_len, la_cpl) && mpw_hit && mpw_dirty && ~wfault;
    end
end
// the verdict is the store's when the look-ahead a cycle ago was this store (addr / len / cpl == sa / sa_len / sa_cpl
// for every store on the lines, checked in simulation)
wire        st_match = pw_v && pw_a == sa && pw_l == sa_len && pw_c == sa_cpl;

// store-to-load forwarding: the last store taken (for 8 cycles - long enough for PUSH -> POP, short enough that no other
// bus master can have written there since); a load of exactly its address and size takes its data in its check, with
// no dcache read (it would have to re-read the set the store just wrote). Not in the VGA window (a planar read acts
// on the latches); a read-modify-write only at the store's privilege level (a store decided fast had a dirty entry
// it may write: the read-modify-write's write check); only stores decided fast (they cannot fault).
reg         fw_v;
reg  [31:0] fw_a, fw_d;
reg  [3:0]  fw_l;
reg  [2:0]  fw_t;
reg  [1:0]  fw_c;
wire        r_fwd = fw_v && ~wr && addr == fw_a && len == fw_l && addr[31:17] != 15'h0005 && ~slow_only && (~rmw || cpl == fw_c);

//------------------------------------------------------------------------------ S, K
reg         s_v, s_wr, s_fast, s_stf, s_orph;   // s_stf: a store decided fast at accept; s_orph: a flushed load (slow)
reg         s_rmw, s_fwd, k_rmw, k_fwd;         // a read-modify-write's load; a load answered from the last store (fw_*)
reg  [31:0] s_a, s_d;
reg  [3:0]  s_l;
reg  [1:0]  s_c;
reg         s_slow;                             // S is on the old ports
reg         s_rr;                               // S reads its set this cycle (K just moved up, or its set was gone): no check
reg         k_v, k_wr, k_fast, k_stf;
reg  [31:0] k_a, k_d;
reg  [3:0]  k_l;
reg  [1:0]  k_c;

// (all registers but the TLB's: tlb_free is its state, tlb_want its pending check / flush requests)
wire        acc_b = ~k_v && ~s_slow && tlb_free && ~tlb_want;
assign acc = acc_b && (~wr || st_match);                            // (a store: once its look-ahead verdict is in)
// without req: the adapter's req includes the core's read_do, which depends on W's write_done - with req in here
// synthesis closed write_done -> core -> read_do -> req -> write_done into a combinational loop (M1c DRC LUTLP-1).
// Meaningful only with req (every user ANDs its own).
assign st_fast = wr && acc && pw_ok;

// S's check
wire        su_s     = s_c == 2'd3;
wire        rfault   = su_s && ~mpl_su;                              // (a load: only U/S)
// a read-modify-write's load: the write check as for a store (U/S, R/W, CR0.WP) and a dirty entry
wire        wfault_s = (su_s && ~mpl_su) || (su_s && mpl_su && ~mpl_rw) || (cr0_wp && ~su_s && ~mpl_rw);
wire        rmw_ok   = ~s_rmw || (mpl_dirty && ~wfault_s);
wire        ld_cand  = s_v && ~s_wr && ~s_slow && ~s_rr && s_fast && ~s_fwd && mpl_hit && ~rfault && rmw_ok;   // may hit
wire        s_fwd_ok = s_v && ~s_wr && ~s_slow && s_fwd;    // answered from the forwarded store
wire        s_ld_ok  = ld_cand && d_qgood && d_ld_hit;
wire        st_cand  = s_v && s_wr && ~s_slow && ~s_rr && s_stf && mpl_hit;     // (its entry still there: a code walk may have replaced it)
wire        s_st_ok  = st_cand && d_st_done;
// a candidate whose pre-read set is gone reads it again now (checked next cycle); a store decided fast with its set
// good but the write queue full waits in S
wire        s_need_rr = (ld_cand && ~d_qgood) || (st_cand && ~d_qgood);
// to the old ports: a load that cannot hit (not fast-eligible, TLB miss, U/S fault, dcache miss), a store not decided fast
wire        s_go_slow = s_v && ~s_slow && ~s_rr && ((~s_wr && ~s_fwd && ~(ld_cand && (~d_qgood || d_ld_hit))) || (s_wr && ~st_cand));
wire        s_slow_end = s_slow && (s_wr ? (o_write_done || o_write_pf || o_write_ac) : (o_read_done || o_read_pf || o_read_ac));
wire        s_drop   = s_v && ~s_wr && ~s_slow && flush;            // a load not yet on the old ports: dropped
wire        s_free   = ~s_v || s_ld_ok || s_fwd_ok || s_st_ok || s_slow_end || s_drop;   // S takes the next one at this edge
wire        take     = req && acc && ~(flush && ~wr);

// the dcache's pre-read: S's own set when it re-reads (s_rr: a register - the RAM address never waits for S's check),
// else the address on the lines
wire [31:0] pre_a    = s_rr ? s_a : addr;
assign pre_do    = 1'b1;
assign pre_index = pre_a[11:4];
assign pre_off   = pre_a[3:0];

// TLB / dcache drive for S
assign mpl_a      = s_a;
assign fast_pages = mpl_pages;
assign fast_hits  = mpl_hits;
assign d_ld       = ld_cand;
assign d_st       = st_cand;
assign d_idx      = s_a[11:4];
assign d_st_paddr = { mpl_page, s_a[11:0] };
assign d_st_len   = s_l[2:0];
assign d_st_data  = s_d;
assign mp_hold    = s_v || k_v;              // (TLB checks and flushes wait for these; the pipe yields to them)
assign mp_hold_c  = s_v || k_v || req;       // (code translations also wait for a request at the door: a store waits a
                                             //  cycle for its look-ahead verdict, which needs the TLB idle - data first)
assign busy       = s_v || k_v;
assign slow       = s_slow;

// the old ports, for S when slow
assign o_read_do       = s_slow && ~s_wr;
assign o_read_address  = s_a;
assign o_read_length   = s_l;
assign o_read_cpl      = s_c;
assign o_write_do      = s_slow && s_wr;
assign o_write_address = s_a;
assign o_write_length  = s_l[2:0];
assign o_write_cpl     = s_c;
assign o_write_data    = s_d;
// a load's fault is reported once and its flag cleared here (the core latches it; a load flushed before W would
// otherwise leave the old read port blocked - its flag only clears with rd_reset)
assign o_rd_reset      = s_slow && ~s_wr && (o_read_pf || o_read_ac);
assign o_orph          = s_v && s_slow && ~s_wr && s_orph;

// results
assign ld_done = ((s_ld_ok || s_fwd_ok) && ~flush) || (s_slow && ~s_wr && o_read_done && ~s_orph && ~flush);
assign ld_data = s_slow ? o_read_data : s_fwd ? { 32'd0, s_d } : d_rdata;
assign ld_pf   = s_slow && ~s_wr && o_read_pf && ~s_orph && ~flush;
assign ld_ac   = s_slow && ~s_wr && o_read_ac && ~s_orph && ~flush;
// (a store decided fast at accept is already done for the core: if it still goes the slow way - its TLB entry was
//  replaced meanwhile - nothing more is reported)
assign st_done = s_slow && s_wr && o_write_done && ~s_stf;
assign st_pf   = s_slow && s_wr && o_write_pf && ~s_stf;
assign st_ac   = s_slow && s_wr && o_write_ac && ~s_stf;

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        s_v <= 1'b0; s_wr <= 1'b0; s_fast <= 1'b0; s_stf <= 1'b0; s_orph <= 1'b0; s_slow <= 1'b0; s_rr <= 1'b0;
        s_rmw <= 1'b0; s_fwd <= 1'b0; k_rmw <= 1'b0; k_fwd <= 1'b0;
        s_a <= 32'd0; s_d <= 32'd0; s_l <= 4'd0; s_c <= 2'd0;
        k_v <= 1'b0; k_wr <= 1'b0; k_fast <= 1'b0; k_stf <= 1'b0; k_a <= 32'd0; k_d <= 32'd0; k_l <= 4'd0; k_c <= 2'd0;
    end
    else if(s_free) begin
        // S retires (or was empty): K moves up, else the new request (acc is low while K is valid: never both)
        s_orph <= 1'b0; s_rr <= k_v;     // (K's set: read in its first cycle in S)
        // a load known slow at accept goes straight to the old read port (no check cycle)
        s_slow <= k_v ? (~k_wr && ~k_fast && ~(flush)) : (take && ~wr && ~r_fast);
        if(k_v) begin
            s_v <= ~(flush && ~k_wr); s_wr <= k_wr; s_fast <= k_fast; s_stf <= k_stf; s_a <= k_a; s_d <= k_d; s_l <= k_l; s_c <= k_c;
            s_rmw <= k_rmw; s_fwd <= k_fwd;
            k_v <= 1'b0;
        end
        else begin
            s_v <= take; s_wr <= wr; s_fast <= r_fast; s_stf <= st_fast; s_a <= addr; s_d <= r_fwd ? fw_d : wdata; s_l <= len; s_c <= cpl;
            s_rmw <= rmw && ~wr; s_fwd <= r_fwd;
        end
    end
    else begin
        // S stays: slow, re-reading, or waiting for the write queue; a new request waits in K
        s_rr <= s_need_rr;
        if(s_go_slow) s_slow <= 1'b1;
        if(s_slow && ~s_wr && flush) s_orph <= 1'b1;
        if(take) begin k_v <= 1'b1; k_wr <= wr; k_fast <= r_fast; k_stf <= st_fast; k_a <= addr; k_d <= r_fwd ? fw_d : wdata; k_l <= len; k_c <= cpl;
                       k_rmw <= rmw && ~wr; k_fwd <= r_fwd; end
        else if(k_v && ~k_wr && flush) k_v <= 1'b0;
    end
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin fw_v <= 1'b0; fw_a <= 32'd0; fw_d <= 32'd0; fw_l <= 4'd0; fw_t <= 3'd0; fw_c <= 2'd0; end
    else begin
        if(take && wr && st_fast) begin fw_v <= 1'b1; fw_a <= addr; fw_d <= wdata; fw_l <= len; fw_t <= 3'd0; fw_c <= cpl; end
        else if(take && wr) fw_v <= 1'b0;        // (a store that may still fault: not forwarded)
        else if(fw_v) begin fw_t <= fw_t + 3'd1; if(fw_t == 3'd7) fw_v <= 1'b0; end
        if(st_pf || st_ac) fw_v <= 1'b0;
    end
end

// synthesis translate_off
always @(posedge clk) if(rst_n && req && wr && (addr != sa || len != sa_len || cpl != sa_cpl))
    $display("[mpchk] %0t store on the lines is not sa: addr %h/%h len %h/%h cpl %h/%h", $time, addr, sa, len, sa_len, cpl, sa_cpl);

integer quiet = 0;
always @(posedge clk) begin
    quiet <= take ? 0 : quiet + 1;
    if(quiet == 200000) $display("[mp] QUIET: req %b acc %b | s_v %b s_wr %b s_slow %b s_fast %b s_stf %b s_a %h | k_v %b | tlb_free %b tlb_want %b | d_qgood %b d_ld_hit %b d_st_done %b",
                                  req, acc, s_v, s_wr, s_slow, s_fast, s_stf, s_a, k_v, tlb_free, tlb_want, d_qgood, d_ld_hit, d_st_done);
end
always @(posedge clk) if($test$plusargs("mptrace")) begin
    if(take) $display("[mp] %0t take %s a %h l %0d d %h fast %b stf %b | s_v %b k_v %b", $time, wr ? "ST" : "LD", addr, len, wdata, r_fast, st_fast, s_v, k_v);
    if(ld_done) $display("[mp] %0t ld_done a %h data %h %s", $time, s_a, ld_data, s_slow ? "slow" : "fast");
    if(s_go_slow) $display("[mp] %0t slow %s a %h", $time, s_wr ? "ST" : "LD", s_a);
    if(s_need_rr) $display("[mp] %0t reread a %h", $time, s_a);
    if(s_st_ok) $display("[mp] %0t st_ok a %h d %h", $time, s_a, s_d);
    if(req && ~acc && ($time % 64'd2000000) == 0) $display("[mp] %0t BLOCKED req %s a %h | s_v %b s_slow %b s_wr %b s_a %h | k_v %b | tlb_free %b tlb_want %b", $time, wr ? "ST" : "LD", addr, s_v, s_slow, s_wr, s_a, k_v, tlb_free, tlb_want);
end
`ifdef VERILATOR
// (simulation) a shadow of every byte stored through the pipe, in the order it takes them, and each load checked
// against it at its result (bytes never stored here are not checked)
logic [7:0] sh [bit [31:0]];
reg  [31:0] ld_q_a [0:3]; reg [3:0] ld_q_l [0:3]; reg [63:0] ld_q_e [0:3]; reg [7:0] ld_q_m [0:3];
integer ldq_rd = 0, ldq_wr = 0, shk, sh_err = 0;
always @(posedge clk) if(rst_n) begin
    if(take && wr) for(shk = 0; shk < 4; shk = shk + 1) if(shk < len) sh[addr + shk] = wdata[8*shk +: 8];
    if(take && ~wr) begin
        ld_q_a[ldq_wr % 4] = addr; ld_q_l[ldq_wr % 4] = len; ld_q_m[ldq_wr % 4] = 8'd0; ld_q_e[ldq_wr % 4] = 64'd0;
        for(shk = 0; shk < 8; shk = shk + 1) if(shk < len && sh.exists(addr + shk)) begin
            ld_q_m[ldq_wr % 4][shk] = 1'b1; ld_q_e[ldq_wr % 4][8*shk +: 8] = sh[addr + shk]; end
        ldq_wr = ldq_wr + 1;
    end
    if(ld_done || ld_pf || ld_ac) begin
        if(ld_done) for(shk = 0; shk < 8; shk = shk + 1) if(ld_q_m[ldq_rd % 4][shk] && ld_data[8*shk +: 8] !== ld_q_e[ldq_rd % 4][8*shk +: 8]) begin
            if(sh_err < 10) $display("[mpchk] %0t MISMATCH load %h len %0d byte %0d: got %h, stored %h (data %h) %s", $time, ld_q_a[ldq_rd % 4],
                                     ld_q_l[ldq_rd % 4], shk, ld_data[8*shk +: 8], ld_q_e[ldq_rd % 4][8*shk +: 8], ld_data, s_slow ? "slow" : "fast");
            sh_err = sh_err + 1; shk = 8;
        end
        ldq_rd = ldq_rd + 1;
    end
    // a flush: every load not done is dropped or orphaned (its result never shows) - none left to check
    if(flush) ldq_rd = ldq_wr;
end
`endif
wire _unused_ok = &{ 1'b0, mpl_dirty, mpl_rw, mpl_pcd, 1'b0 };
// synthesis translate_on
endmodule
