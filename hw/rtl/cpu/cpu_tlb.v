// cpu_tlb: our TLB and page-walk unit - a drop-in for ao486's `tlb` (same ports and
// protocol, docs/MEMORY_UNIT_SPEC.md sections 2 and 4), selected with `define OWN_TLB
// (memory.v).
//
// One request at a time, from a single state machine. Priority in IDLE: INVLPG, flush-all,
// write (#AC check first), TLB check, read (#AC check first), code translation. While a
// posted write is still on its way to the dcache, IDLE starts nothing.
//
// Entries: 64, 16 sets x 4 ways (set = linear[15:12]) in LUT RAM; valid bits in flops;
// replacement: an invalid way, else a per-set round-robin pointer. An entry holds the
// physical page, PWT, PCD, the combined R/W and U/S of PDE and PTE, and "dirty" = the walk
// was for a write. A write that hits a non-dirty entry is a miss (the entry is dropped) so
// the walk sets the PTE's D bit.
//
// Differences from ao486's tlb (deliberate):
//  - a flush-all arriving in the same idle cycle as an INVLPG is deferred, not lost (B6);
//  - a check fault that completes after exe_reset is not latched (B5);
//  - 64 set-associative entries instead of 32 fully associative.
//
// `define TLB_LEAN: the same TLB (cycle for cycle) in ~40 % fewer LUTs - one dcache address path for both ports,
// valid bits and replacement pointers in LUT RAM with a per-set stale bit for flush-all (docs/TLB.md).

// (#58 step 3) with core 2 on the memory pipe the TLB's old shortcuts for the core's reads have nothing to serve: the
// second read port (M2) and the read starting in a posted write's second cycle (M1) - the pipe's slow requests take
// the plain path
module cpu_tlb(
    input               clk,
    input               rst_n,
    input               pr_reset,
    input               rd_reset,
    input               exe_reset,
    input               wr_reset,
    input               cr0_pg,
    input               cr0_wp,
    input               cr0_am,
    input               cr0_cd,
    input               cr0_nw,
    input               acflag,
    input   [31:0]      cr3,
    input               pipeline_after_read_empty,
    input               pipeline_after_prefetch_empty,
    output reg  [31:0]  tlb_code_pf_cr2,
    output reg  [15:0]  tlb_code_pf_error_code,
    output reg  [31:0]  tlb_check_pf_cr2,
    output reg  [15:0]  tlb_check_pf_error_code,
    output reg  [31:0]  tlb_write_pf_cr2,
    output reg  [15:0]  tlb_write_pf_error_code,
    output reg  [31:0]  tlb_read_pf_cr2,
    output reg  [15:0]  tlb_read_pf_error_code,
    input               tlbflushsingle_do,
    output              tlbflushsingle_done,
    input   [31:0]      tlbflushsingle_address,
    input               tlbflushall_do,
    input               tlbread_do,
    output              tlbread_done,
    output              tlbread_page_fault,
    output              tlbread_ac_fault,
    output              tlbread_retry,
    input   [1:0]       tlbread_cpl,
    input   [31:0]      tlbread_address,
    input   [3:0]       tlbread_length,
    input   [3:0]       tlbread_length_full,
    input               tlbread_lock,
    input               tlbread_rmw,
    output  [63:0]      tlbread_data,
    input               tlbwrite_do,
    output              tlbwrite_done,
    output              tlb_write_posted,
    output              tlbwrite_page_fault,
    output              tlbwrite_ac_fault,
    input   [1:0]       tlbwrite_cpl,
    input   [31:0]      tlbwrite_address,
    input   [2:0]       tlbwrite_length,
    input   [2:0]       tlbwrite_length_full,
    input               tlbwrite_lock,
    input               tlbwrite_rmw,
    input   [31:0]      tlbwrite_data,
    input               tlbcheck_do,
    output reg          tlbcheck_done,
    output              tlbcheck_page_fault,
    input   [31:0]      tlbcheck_address,
    input               tlbcheck_rw,
    output reg          dcacheread_do,
    input               dcacheread_done,
    output reg  [3:0]   dcacheread_length,
    output              dcacheread_cache_disable,
    output      [31:0]  dcacheread_address,
    input   [63:0]      dcacheread_data,
    output reg          dcachewrite_do,
    input               dcachewrite_done,
    output reg  [2:0]   dcachewrite_length,
    output              dcachewrite_cache_disable,
    output      [31:0]  dcachewrite_address,
    output reg          dcachewrite_write_through,
    output reg  [31:0]  dcachewrite_data,
    input               tlbcoderequest_do,
    input       [31:0]  tlbcoderequest_address,
    input               tlbcoderequest_su,
    output reg          tlbcode_do,
    output      [31:0]  tlbcode_linear,
    output reg  [31:0]  tlbcode_physical,
    output reg          tlbcode_cache_disable,
    output reg          prefetchfifo_signal_pf_do,
    input               dcachewrite_done_now,   // (M1) the dcache's write done as it happens (dcachewrite_done: a cycle late)
    // (MEMPIPE, docs/MEMPIPE.md) the memory pipe's two lookups - the request being checked (S) and a store being
    // accepted from W - and its hold on the state machine: while the pipe holds a request, IDLE starts nothing but
    // the pipe's own slow requests (read / write); the pipe yields while a code translation, check or flush waits
    input       [31:0]  mpl_a,
    output      [79:0]  mpl_pages,              // the set's 4 physical pages (way 0 = the linear page, paging off)
    output      [3:0]   mpl_hits,
    output              mpl_hit,                // a valid entry (or paging off)
    output              mpl_dirty, mpl_rw, mpl_su, mpl_pcd,
    output      [19:0]  mpl_page,
    input       [31:0]  mpw_a,
    output              mpw_hit, mpw_dirty, mpw_rw, mpw_su,
    input               mp_hold,
    input               mp_hold_c,              // (code translations: also a request waiting at the pipe's door)
    output              tlb_free,               // IDLE, no posted write on its way, nothing being walked
    output              tlb_want                // a check or flush waits
);

//------------------------------------------------------------------------------ states
localparam [4:0] S_IDLE = 5'd0, S_CODE_CHECK = 5'd1, S_LOAD_PDE = 5'd2, S_LOAD_PTE_START = 5'd3,
                 S_LOAD_PTE = 5'd4, S_LOAD_PTE_END = 5'd5, S_SAVE_PDE = 5'd6, S_SAVE_PTE_START = 5'd7,
                 S_SAVE_PTE = 5'd8, S_CHECK_CHECK = 5'd9, S_WRITE_CHECK = 5'd10, S_WRITE_WAIT_START = 5'd11,
                 S_WRITE_WAIT = 5'd12, S_WRITE_DOUBLE = 5'd13, S_READ_CHECK = 5'd14, S_READ_WAIT_START = 5'd15,
                 S_READ_WAIT = 5'd16, S_RETRY = 5'd17;
localparam [1:0] T_READ = 2'd0, T_WRITE = 2'd1, T_CHECK = 2'd2, T_CODE = 2'd3;
localparam [1:0] WD_NONE = 2'd0, WD_CHECK = 2'd1, WD_RESTART = 2'd2;

reg [4:0]  state;
reg [1:0]  current_type;
reg [31:0] linear;
reg        su, rw, wp;
reg [31:0] pde, pte;
reg [1:0]  write_double_state;
reg [31:0] write_double_linear;
reg        read_pf, write_pf, check_pf, code_pf, read_ac, write_ac;
reg        pr_reset_waiting, flushall_waiting;
reg        wpost, wpost_done;
reg        check_cancelled;

wire       wpost_busy = (wpost && ~dcachewrite_done) || wpost_done;
wire       idle       = state == S_IDLE && ~wpost_busy;
// (M1, #39) a read may also start in a posted write's second cycle, when the dcache finishes that write now and no
// other write / check waits (a younger store's write must still go first): the dcache pre-reads the read's set
// during its write cycle, so the read can hit in its check cycle - one cycle less for a load behind a store
wire       idle_rd    = idle;

assign tlbread_data        = dcacheread_data;
assign tlbread_page_fault  = read_pf;
assign tlbread_ac_fault    = read_ac;
assign tlbwrite_page_fault = write_pf;
assign tlbwrite_ac_fault   = write_ac;
assign tlbcheck_page_fault = check_pf;
assign tlbcode_linear      = linear;
assign tlb_write_posted    = wpost;

wire [31:0] cr3_base = { cr3[31:12], 12'd0 };
wire        cr3_pwt  = cr3[3];
wire        cr3_pcd  = cr3[4];

// memory type (always write-through; A0000-BFFFF uncached)
// uncached memory types: the VGA window A0000h-BFFFFh, and the SVGA framebuffer window E0000000h-E0FFFFFFh (the
// 2D blitter writes the framebuffer behind the L1's back; its registers are memory mapped at E0FFF000h -
// docs/ACCEL_2D.md)
function mt_uc(input [31:0] p); mt_uc = (p[31:4] >= 28'h000A000 && p[31:4] < 28'h000C000) || p[31:24] == 8'hE0; endfunction

//------------------------------------------------------------------------------ entry store
// set index: linear[15:12]; tag: linear[31:16]
reg  [40:0] way0 [0:15];
reg  [40:0] way1 [0:15];
reg  [40:0] way2 [0:15];
reg  [40:0] way3 [0:15];
`ifdef TLB_LEAN
// valid bits and replacement pointers in LUT RAM (read and written at look_set); a flush-all marks every set
// stale (16 flops) instead of clearing 64 valid flops: an entry is valid if its bit is set and its set is not
// stale; the first entry written into a stale set clears the set's other valid bits (docs/TLB.md)
reg  [3:0]  vram [0:15];
reg  [1:0]  rr [0:15];
reg  [15:0] stale;
wire [3:0]  v_raw  = vram[look_set];
wire        s_cur  = stale[look_set];
wire [3:0]  v_eff  = v_raw & {4{~s_cur}};
wire [15:0] val0 = 16'd0, val1 = 16'd0, val2 = 16'd0, val3 = 16'd0;    // (unused)
// synthesis translate_off
integer k; initial for(k = 0; k < 16; k = k + 1) begin vram[k] = 4'd0; rr[k] = 2'd0; end
// synthesis translate_on
`else
reg  [15:0] val0, val1, val2, val3;
reg  [1:0]  rr [0:15];
`endif

// field layout: [40:25] tag, [24:5] physical page, [4] pwt, [3] pcd, [2] rw, [1] su, [0] dirty
// (in IDLE the lookup serves INVLPG, else the incoming write: the fast posted write below)
wire [31:0] look_a   = ~idle ? linear : tlbflushsingle_do ? tlbflushsingle_address : tlbwrite_address;
wire [3:0]  look_set = look_a[15:12];
wire [15:0] look_tag = look_a[31:16];
wire [40:0] e0 = way0[look_set], e1 = way1[look_set], e2 = way2[look_set], e3 = way3[look_set];
wire        t0 = e0[40:25] == look_tag, t1 = e1[40:25] == look_tag, t2 = e2[40:25] == look_tag, t3 = e3[40:25] == look_tag;
`ifdef TLB_LEAN
wire        h0 = t0 && v_eff[0], h1 = t1 && v_eff[1], h2 = t2 && v_eff[2], h3 = t3 && v_eff[3];
`else
wire        h0 = t0 && val0[look_set], h1 = t1 && val1[look_set], h2 = t2 && val2[look_set], h3 = t3 && val3[look_set];
`endif
wire        hit = h0 || h1 || h2 || h3;
wire [40:0] he  = h0 ? e0 : h1 ? e1 : h2 ? e2 : e3;
// a write-intent lookup that hits a non-dirty entry is a miss (the walk sets D)
wire        translate_valid    = hit && (~rw || he[0]);
wire [31:0] translate_physical = { he[24:5], linear[11:0] };
wire        translate_pwt      = he[4];
wire        translate_pcd      = he[3];
wire        translate_rw       = he[2];
wire        translate_su       = he[1];

//------------------------------------------------------------------------------ the memory pipe's lookups (MEMPIPE)
// Extra read ports of the entry arrays (LUT RAM), one per lookup; with paging off every address "hits" with its
// own page (way 0), as the fast-hit path does.
`ifdef TLB_LEAN
wire [3:0]  mpl_set = mpl_a[15:12], mpw_set = mpw_a[15:12];
wire [3:0]  mpl_v = vram[mpl_set] & {4{~stale[mpl_set]}};
wire [3:0]  mpw_v = vram[mpw_set] & {4{~stale[mpw_set]}};
`else
wire [3:0]  mpl_set = mpl_a[15:12], mpw_set = mpw_a[15:12];
wire [3:0]  mpl_v = { val3[mpl_set], val2[mpl_set], val1[mpl_set], val0[mpl_set] };
wire [3:0]  mpw_v = { val3[mpw_set], val2[mpw_set], val1[mpw_set], val0[mpw_set] };
`endif
wire [40:0] ml0 = way0[mpl_set], ml1 = way1[mpl_set], ml2 = way2[mpl_set], ml3 = way3[mpl_set];
wire [3:0]  mlh = { mpl_v[3] && ml3[40:25] == mpl_a[31:16], mpl_v[2] && ml2[40:25] == mpl_a[31:16],
                    mpl_v[1] && ml1[40:25] == mpl_a[31:16], mpl_v[0] && ml0[40:25] == mpl_a[31:16] };
wire [40:0] mle = mlh[0] ? ml0 : mlh[1] ? ml1 : mlh[2] ? ml2 : ml3;
assign mpl_pages = { ml3[24:5], ml2[24:5], ml1[24:5], cr0_pg ? ml0[24:5] : mpl_a[31:12] };
assign mpl_hits  = cr0_pg ? mlh : 4'b0001;
assign mpl_hit   = ~cr0_pg || |mlh;
assign mpl_dirty = ~cr0_pg || mle[0];
assign mpl_rw    = ~cr0_pg || mle[2];
assign mpl_su    = ~cr0_pg || mle[1];
assign mpl_pcd   = cr0_pg && mle[3];
assign mpl_page  = cr0_pg ? mle[24:5] : mpl_a[31:12];
wire [40:0] mw0 = way0[mpw_set], mw1 = way1[mpw_set], mw2 = way2[mpw_set], mw3 = way3[mpw_set];
wire [3:0]  mwh = { mpw_v[3] && mw3[40:25] == mpw_a[31:16], mpw_v[2] && mw2[40:25] == mpw_a[31:16],
                    mpw_v[1] && mw1[40:25] == mpw_a[31:16], mpw_v[0] && mw0[40:25] == mpw_a[31:16] };
wire [40:0] mwe = mwh[0] ? mw0 : mwh[1] ? mw1 : mwh[2] ? mw2 : mw3;
assign mpw_hit   = ~cr0_pg || |mwh;
assign mpw_dirty = ~cr0_pg || mwe[0];
assign mpw_rw    = ~cr0_pg || mwe[2];
assign mpw_su    = ~cr0_pg || mwe[1];
assign tlb_free  = state == S_IDLE && ~wpost_busy;
// (#58 step 3) the pipe's slow loads take the plain read - no fast hit, no pre-read of the TLB's own (the dcache's
// pre-read and page compare are the pipe's)
// (not code translations: data first, as in IDLE's order - a code walk retries until the pipeline is empty when it
//  must set an Accessed bit, and the pipeline only empties if its loads get through; the code request starts
//  whenever the pipe holds nothing)
assign tlb_want  = tlbcheck_do || tlbflushsingle_do || tlbflushall_do || flushall_waiting;

//------------------------------------------------------------------------------ permission check
wire in_walk_end = state == S_LOAD_PTE_END;
wire rw_entry = in_walk_end ? (pde[1] & pte[1]) : translate_rw;
wire su_entry = in_walk_end ? (pde[2] & pte[2]) : translate_su;
wire fault = (su && ~su_entry) || (su && su_entry && ~rw_entry && rw) || (wp && ~su && ~rw_entry && rw);
wire rw_before_pte = pde[1] & dcacheread_data[1];
wire su_before_pte = pde[2] & dcacheread_data[2];
wire fault_before_pte = (su && ~su_before_pte) || (su && su_before_pte && ~rw_before_pte && rw) || (wp && ~su && ~rw_before_pte && rw);

//------------------------------------------------------------------------------ request acceptance (IDLE)
wire acc_flushsingle = idle && tlbflushsingle_do && ~mp_hold;     // (MEMPIPE: not while the pipe holds a request)
wire acc_flushall    = idle && ~tlbflushsingle_do && (tlbflushall_do || flushall_waiting) && ~mp_hold;
wire wr_misaligned   = (tlbwrite_length_full == 3'd2 && tlbwrite_address[0]) || (tlbwrite_length_full == 3'd4 && tlbwrite_address[1:0] != 2'b00);
wire rd_misaligned   = (tlbread_length_full == 4'd2 && tlbread_address[0]) || (tlbread_length_full == 4'd4 && tlbread_address[1:0] != 2'b00);
// (MEMPIPE: a flush waiting for the pipe to empty does not stop the pipe's own slow request - it needs the TLB to finish)
wire idle_free       = idle && (mp_hold || (~tlbflushsingle_do && ~(tlbflushall_do || flushall_waiting)));
// fast posted write: decided in IDLE, on the incoming address, when nothing else is needed - not
// locked, within one page, paging off or a hit on a dirty entry with no permission fault. It is
// posted to the dcache this cycle (done the next, registered: wpost_done) instead of a cycle
// later from S_WRITE_CHECK; anything else (miss, clean entry, fault) goes through S_WRITE_CHECK.
wire fw_wd    = cr0_pg && tlbwrite_length != tlbwrite_length_full &&
                { 1'b0, tlbwrite_address[11:0] } + { 10'd0, tlbwrite_length_full } >= 13'h1000;
wire fw_su    = tlbwrite_cpl == 2'd3;
// the write's physical address and cache-disable from the lookup address - shared by the fast path
// (IDLE: look_a = the incoming write) and S_WRITE_CHECK (look_a = linear)
wire [31:0] wr_phys = cr0_pg ? { he[24:5], look_a[11:0] } : look_a;
wire        wr_cd   = cr0_cd || (cr0_pg && he[3]) || mt_uc(wr_phys);
wire fw_fault = (fw_su && ~translate_su) || (fw_su && translate_su && ~translate_rw) || (cr0_wp && ~fw_su && ~translate_rw);
wire acc_write_ac    = idle_free && ~wr_reset && tlbwrite_do && ~write_ac && cr0_am && acflag && tlbwrite_cpl == 2'd3 && wr_misaligned;
wire acc_write       = idle_free && ~acc_write_ac && ~wr_reset && tlbwrite_do && ~write_pf && ~write_ac;
wire acc_check       = idle_free && ~acc_write_ac && ~acc_write && ~exe_reset && tlbcheck_do && ~tlbcheck_done && ~check_pf && ~mp_hold;
wire idle_free_rd    = idle_rd && (mp_hold || (~tlbflushsingle_do && ~(tlbflushall_do || flushall_waiting)));
wire acc_read_ac     = idle_free_rd && ~acc_write_ac && ~acc_write && ~acc_check &&
                       ~rd_reset && tlbread_do && ~read_ac && cr0_am && acflag && tlbread_cpl == 2'd3 && rd_misaligned;
wire acc_read        = idle_free_rd && ~acc_write_ac && ~acc_write && ~acc_check && ~acc_read_ac &&
                       ~rd_reset && tlbread_do && ~read_pf && ~read_ac;
wire acc_code        = idle_free && ~acc_write_ac && ~acc_write && ~acc_check && ~acc_read_ac && ~acc_read &&
                       ~pr_reset && tlbcoderequest_do && ~code_pf && ~tlbcode_do && ~mp_hold_c;

//------------------------------------------------------------------------------ walk helpers
wire [31:0] pde_addr   = { cr3_base[31:12], linear[31:22], 2'd0 };
wire [31:0] pte_addr   = { pde[31:12], linear[21:12], 2'd0 };
wire        need_pde_a = ~pde[5];
wire        need_pte_ad= ~pte[5] || (~pte[6] && rw);
wire [31:0] pte_new    = pte | 32'h20 | ((~pte[6] && rw) ? 32'h40 : 32'h0);
// the retry rule (spec 4.6), evaluated on the PTE as it arrives
wire        retry_now  = ((current_type == T_READ && ~pipeline_after_read_empty) ||
                          (current_type == T_CODE && (~pipeline_after_prefetch_empty || pr_reset_waiting))) &&
                         (~pde[5] || ~dcacheread_data[5] || (~dcacheread_data[6] && rw));
wire        code_live  = ~pr_reset && ~pr_reset_waiting;

//------------------------------------------------------------------------------ the state machine
// combinational outputs and next state
reg [4:0]  n_state;
reg        set_read_done, set_write_done_wait, set_retry, set_wpost;
reg        set_read_pf, set_write_pf, set_check_pf, set_code_pf, set_check_done, set_code_do;
reg [15:0] pf_err;
reg        tlb_write, tlb_flush_way_on_rw_miss;
reg        flushsingle_now, flushall_now;
reg [31:0] code_phys; reg code_cd;
reg [1:0]  n_type; reg n_wd; reg [1:0] n_wd_state; reg [31:0] n_linear;
reg        load_pde, load_pte;
reg [31:0] c_rd_addr, c_wr_addr; reg c_rd_cd, c_wr_cd;     // (the reference TLB's dcache addresses; TLB_LEAN: unused)

always @(*) begin
    n_state = state;
    dcacheread_do = 1'b0; c_rd_addr = 32'd0; dcacheread_length = 4'd0; c_rd_cd = 1'b0;
    dcachewrite_do = 1'b0; c_wr_addr = 32'd0; dcachewrite_length = 3'd0; c_wr_cd = 1'b0;
    dcachewrite_write_through = 1'b0; dcachewrite_data = 32'd0;
    prefetchfifo_signal_pf_do = 1'b0;
    set_read_done = 1'b0; set_write_done_wait = 1'b0; set_retry = 1'b0; set_wpost = 1'b0;
    set_read_pf = 1'b0; set_write_pf = 1'b0; set_check_pf = 1'b0; set_code_pf = 1'b0;
    set_check_done = 1'b0; set_code_do = 1'b0; pf_err = 16'd0;
    tlb_write = 1'b0; tlb_flush_way_on_rw_miss = 1'b0; flushsingle_now = 1'b0; flushall_now = 1'b0;
    code_phys = 32'd0; code_cd = 1'b0;
    n_type = current_type; n_wd = 1'b0; n_wd_state = write_double_state; n_linear = linear;
    load_pde = 1'b0; load_pte = 1'b0;

    case(state)
    S_IDLE: begin
        if(acc_flushsingle)      flushsingle_now = 1'b1;
        else if(acc_flushall)    flushall_now = 1'b1;
        else if(acc_write && ~tlbwrite_lock && ~fw_wd && (~cr0_pg || (hit && he[0] && ~fw_fault))) begin
            dcachewrite_do = 1'b1;                              // fast posted write
            c_wr_addr = wr_phys;                                // (look_a is the incoming address here)
            dcachewrite_length = tlbwrite_length;
            c_wr_cd = wr_cd;
            dcachewrite_write_through = 1'b1;
            dcachewrite_data = tlbwrite_data;
            set_wpost = 1'b1;
        end
        else if(acc_write)       begin n_state = S_WRITE_CHECK; n_linear = tlbwrite_address; end
        else if(acc_check)       begin n_state = S_CHECK_CHECK; n_linear = tlbcheck_address; end
        else if(acc_read)        begin n_state = S_READ_CHECK;  end
        else if(acc_code)        begin n_state = S_CODE_CHECK;  end
        // (T55) linear for a read or a code request: chosen by the read request alone, not by acc_read / acc_code (the
        // address the core is still adding up -> its store-overlap check -> mp_req -> acc_read -> this 32-bit
        // multiplexer was -0.5 ns at 55 MHz). With neither accepted linear takes an unused address: in IDLE (idle) it
        // is not looked up (look_a), and the cycle's tlbcode_do still sees the old value.
        if(idle && ~acc_flushsingle && ~acc_flushall && ~acc_write && ~acc_check)
            n_linear = (tlbread_do && ~rd_reset && ~read_pf && ~read_ac) ? tlbread_address : tlbcoderequest_address;
    end

    S_READ_CHECK, S_WRITE_CHECK, S_CHECK_CHECK, S_CODE_CHECK: begin
        if(state == S_CODE_CHECK && (pr_reset || pr_reset_waiting)) n_state = S_IDLE;
        else if(~cr0_pg || translate_valid) begin
            if(cr0_pg && fault) begin
                pf_err = { 13'd0, su, rw, 1'b1 };
                case(state)
                S_READ_CHECK:  set_read_pf = 1'b1;
                S_WRITE_CHECK: set_write_pf = 1'b1;
                S_CHECK_CHECK: set_check_pf = 1'b1;
                default:       begin set_code_pf = 1'b1; prefetchfifo_signal_pf_do = 1'b1; end
                endcase
                n_state = S_IDLE;
            end
            else if(state == S_WRITE_CHECK && translate_valid && write_double_state != WD_NONE) n_state = S_WRITE_DOUBLE;
            else begin
                case(state)
                S_READ_CHECK: begin
                    dcacheread_do = 1'b1;
                    c_rd_addr = cr0_pg ? translate_physical : linear;
                    dcacheread_length = tlbread_length;
                    c_rd_cd = cr0_cd || (cr0_pg && translate_pcd) || mt_uc(c_rd_addr);
                    n_state = S_READ_WAIT;
                end
                S_WRITE_CHECK: begin
                    dcachewrite_do = 1'b1;
                    c_wr_addr = wr_phys;                        // (look_a is linear here: the same logic as the fast path)
                    dcachewrite_length = tlbwrite_length;
                    c_wr_cd = wr_cd;
                    dcachewrite_write_through = 1'b1;
                    dcachewrite_data = tlbwrite_data;
                    if(~tlbwrite_lock) begin set_wpost = 1'b1; n_state = S_IDLE; end      // posted
                    else n_state = S_WRITE_WAIT;
                end
                S_CHECK_CHECK: begin set_check_done = 1'b1; n_state = S_IDLE; end
                default: begin
                    code_phys = cr0_pg ? translate_physical : linear;
                    code_cd = cr0_cd || (cr0_pg && translate_pcd) || mt_uc(code_phys);
                    set_code_do = 1'b1; n_state = S_IDLE;
                end
                endcase
            end
        end
        else begin                                              // miss: read the PDE
            if(rw && hit) tlb_flush_way_on_rw_miss = 1'b1;      // (a clean entry, write intent)
            dcacheread_do = 1'b1; c_rd_addr = pde_addr; dcacheread_length = 4'd4;
            c_rd_cd = cr0_cd || cr3_pcd || mt_uc(pde_addr);
            n_type = (state == S_READ_CHECK) ? T_READ : (state == S_WRITE_CHECK) ? T_WRITE : (state == S_CHECK_CHECK) ? T_CHECK : T_CODE;
            n_state = S_LOAD_PDE;
        end
    end

    S_LOAD_PDE: if(dcacheread_done) begin
        load_pde = 1'b1;
        if(~dcacheread_data[0]) begin
            pf_err = { 13'd0, su, rw, 1'b0 };
            case(current_type)
            T_CODE:  if(code_live) begin set_code_pf = 1'b1; prefetchfifo_signal_pf_do = 1'b1; end
            T_CHECK: set_check_pf = 1'b1;
            T_WRITE: set_write_pf = 1'b1;
            default: set_read_pf = 1'b1;
            endcase
            n_state = S_IDLE;
        end
        else n_state = S_LOAD_PTE_START;
    end

    S_LOAD_PTE_START: begin
        dcacheread_do = 1'b1; c_rd_addr = pte_addr; dcacheread_length = 4'd4;
        c_rd_cd = cr0_cd || pde[4] || mt_uc(pte_addr);
        n_state = S_LOAD_PTE;
    end

    S_LOAD_PTE: if(dcacheread_done) begin
        load_pte = 1'b1;
        if(~dcacheread_data[0] || fault_before_pte) begin
            pf_err = { 13'd0, su, rw, dcacheread_data[0] };
            case(current_type)
            T_CODE:  if(code_live) begin set_code_pf = 1'b1; prefetchfifo_signal_pf_do = 1'b1; end
            T_CHECK: set_check_pf = 1'b1;
            T_WRITE: set_write_pf = 1'b1;
            default: set_read_pf = 1'b1;
            endcase
            n_state = S_IDLE;
        end
        else if(retry_now) n_state = S_RETRY;
        else n_state = S_LOAD_PTE_END;
    end

    S_RETRY: begin set_retry = current_type == T_READ; n_state = S_IDLE; end

    S_LOAD_PTE_END: begin
        tlb_write = 1'b1;
        if(need_pde_a) begin
            dcachewrite_do = 1'b1; c_wr_addr = pde_addr; dcachewrite_length = 3'd4;
            c_wr_cd = cr0_cd || cr3_pcd || mt_uc(pde_addr);
            dcachewrite_write_through = 1'b1; dcachewrite_data = pde | 32'h20;
            n_state = S_SAVE_PDE;
        end
        else if(need_pte_ad) begin
            dcachewrite_do = 1'b1; c_wr_addr = pte_addr; dcachewrite_length = 3'd4;
            c_wr_cd = cr0_cd || pde[4] || mt_uc(pte_addr);
            dcachewrite_write_through = 1'b1; dcachewrite_data = pte_new;
            n_state = S_SAVE_PTE;
        end
        else if(current_type == T_WRITE && write_double_state != WD_NONE) n_state = S_WRITE_DOUBLE;
        else if(current_type == T_WRITE) begin
            dcachewrite_do = 1'b1; c_wr_addr = { pte[31:12], linear[11:0] }; dcachewrite_length = tlbwrite_length;
            c_wr_cd = cr0_cd || pte[4] || mt_uc(c_wr_addr);
            dcachewrite_write_through = 1'b1; dcachewrite_data = tlbwrite_data;
            n_state = S_WRITE_WAIT;
        end
        else if(current_type == T_READ) n_state = S_READ_WAIT_START;
        else n_state = S_IDLE;                                  // check / code: re-enter and hit
    end

    S_SAVE_PDE: if(dcachewrite_done) begin
        if(need_pte_ad) n_state = S_SAVE_PTE_START;
        else if(current_type == T_WRITE) n_state = S_WRITE_WAIT_START;
        else if(current_type == T_READ) begin
            dcacheread_do = 1'b1; c_rd_addr = { pte[31:12], linear[11:0] }; dcacheread_length = tlbread_length;
            c_rd_cd = cr0_cd || pte[4] || mt_uc(c_rd_addr);
            n_state = S_READ_WAIT;
        end
        else n_state = S_IDLE;
    end

    S_SAVE_PTE_START: begin
        dcachewrite_do = 1'b1; c_wr_addr = pte_addr; dcachewrite_length = 3'd4;
        c_wr_cd = cr0_cd || pde[4] || mt_uc(pte_addr);
        dcachewrite_write_through = 1'b1; dcachewrite_data = pte_new;
        n_state = S_SAVE_PTE;
    end

    S_SAVE_PTE: if(dcachewrite_done) begin
        if(current_type == T_WRITE) n_state = S_WRITE_WAIT_START;
        else if(current_type == T_READ) begin
            dcacheread_do = 1'b1; c_rd_addr = { pte[31:12], linear[11:0] }; dcacheread_length = tlbread_length;
            c_rd_cd = cr0_cd || pte[4] || mt_uc(c_rd_addr);
            n_state = S_READ_WAIT;
        end
        else n_state = S_IDLE;
    end

    S_READ_WAIT_START: begin
        dcacheread_do = 1'b1; c_rd_addr = { pte[31:12], linear[11:0] }; dcacheread_length = tlbread_length;
        c_rd_cd = cr0_cd || pte[4] || mt_uc(c_rd_addr);
        n_state = S_READ_WAIT;
    end

    S_WRITE_WAIT_START: begin
        if(write_double_state != WD_NONE) n_state = S_WRITE_DOUBLE;
        else begin
            dcachewrite_do = 1'b1; c_wr_addr = { pte[31:12], linear[11:0] }; dcachewrite_length = tlbwrite_length;
            c_wr_cd = cr0_cd || pte[4] || mt_uc(c_wr_addr);
            dcachewrite_write_through = 1'b1; dcachewrite_data = tlbwrite_data;
            n_state = S_WRITE_WAIT;
        end
    end

    S_WRITE_DOUBLE: begin
        // first pass: check the second page; second pass: back to the first page and write
        if(write_double_state == WD_CHECK) begin n_linear = { linear[31:12], 12'd0 } + 32'h1000; n_wd = 1'b1; n_wd_state = WD_RESTART; end
        else begin n_linear = write_double_linear; n_wd_state = WD_NONE; end
        n_state = S_WRITE_CHECK;
    end

    S_READ_WAIT:  if(dcacheread_done)  begin set_read_done = 1'b1; n_state = S_IDLE; end
    S_WRITE_WAIT: if(dcachewrite_done) begin set_write_done_wait = 1'b1; n_state = S_IDLE; end
    default: n_state = S_IDLE;
    endcase
end

//------------------------------------------------------------------------------ dcache addresses
`ifdef TLB_LEAN
// one address / cache-disable for both dcache ports (at most one of dcacheread_do / dcachewrite_do is set in a
// cycle): the lookup's physical address (wr_phys / wr_cd, also the code translation's) or one of the three walk
// addresses, each with its own mt_uc. The values while neither request is set are don't-cares (cpu_memory muxes
// them with the do signals). docs/TLB.md.
wire        a_chk   = state == S_READ_CHECK || state == S_WRITE_CHECK || state == S_CHECK_CHECK || state == S_CODE_CHECK;
wire        a_pde   = a_chk || (in_walk_end && need_pde_a);
wire        a_pte   = state == S_LOAD_PTE_START || state == S_SAVE_PTE_START || (in_walk_end && need_pte_ad);
wire [31:0] a_walk  = a_pde ? pde_addr : a_pte ? pte_addr : { pte[31:12], linear[11:0] };
wire        a_wcd   = cr0_cd || (a_pde ? cr3_pcd : a_pte ? pde[4] : pte[4]) || mt_uc(a_walk);
wire        a_look  = state == S_IDLE || (a_chk && (~cr0_pg || translate_valid));
assign dcacheread_address        = a_look ? wr_phys : a_walk;
assign dcachewrite_address       = dcacheread_address;
assign dcacheread_cache_disable  = a_look ? wr_cd : a_wcd;
assign dcachewrite_cache_disable = dcacheread_cache_disable;
`else
assign dcacheread_address        = c_rd_addr;
assign dcachewrite_address       = c_wr_addr;
assign dcacheread_cache_disable  = c_rd_cd;
assign dcachewrite_cache_disable = c_wr_cd;
`endif

assign tlbread_done        = set_read_done;
assign tlbwrite_done       = wpost_done || set_write_done_wait;
assign tlbread_retry       = set_retry;
assign tlbflushsingle_done = flushsingle_now;

//------------------------------------------------------------------------------ registers
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        state <= S_IDLE; current_type <= T_READ; linear <= 32'd0; su <= 1'b0; rw <= 1'b0; wp <= 1'b0;
        pde <= 32'd0; pte <= 32'd0; write_double_state <= WD_NONE; write_double_linear <= 32'd0;
        wpost <= 1'b0; wpost_done <= 1'b0;
        tlbcheck_done <= 1'b0; tlbcode_do <= 1'b0; tlbcode_physical <= 32'd0; tlbcode_cache_disable <= 1'b0;
    end
    else begin
        state <= n_state; current_type <= n_type; linear <= n_linear;
        if(load_pde) pde <= dcacheread_data[31:0];
        if(load_pte) pte <= dcacheread_data[31:0];
        if(n_wd) write_double_linear <= linear;
        write_double_state <= n_wd_state;
        // request attributes
        if(acc_write) begin
            su <= tlbwrite_cpl == 2'd3; rw <= 1'b1; wp <= cr0_wp;
            write_double_state <= (cr0_pg && tlbwrite_length != tlbwrite_length_full &&
                                   { 1'b0, tlbwrite_address[11:0] } + { 10'd0, tlbwrite_length_full } >= 13'h1000) ? WD_CHECK : WD_NONE;
        end
        if(acc_check) begin su <= 1'b0; rw <= tlbcheck_rw; wp <= cr0_wp; write_double_state <= WD_NONE; end
        if(acc_read)  begin su <= tlbread_cpl == 2'd3; rw <= tlbread_rmw; wp <= cr0_wp; write_double_state <= WD_NONE; end
        if(acc_code)  begin su <= tlbcoderequest_su; rw <= 1'b0; wp <= cr0_wp; write_double_state <= WD_NONE; end
        // posted writes
        wpost_done <= set_wpost;
        if(set_wpost) wpost <= 1'b1; else if(dcachewrite_done) wpost <= 1'b0;
        // pulses
        if(idle) tlbcheck_done <= 1'b0; else if(set_check_done) tlbcheck_done <= 1'b1;
        if(idle) tlbcode_do <= 1'b0;    else if(set_code_do) begin tlbcode_do <= 1'b1;
`ifdef TLB_LEAN
            tlbcode_physical <= wr_phys; tlbcode_cache_disable <= wr_cd; end           // (= code_phys / code_cd)
`else
            tlbcode_physical <= code_phys; tlbcode_cache_disable <= code_cd; end
`endif
    end
end

// fault flags: read_pf / write_pf are pulses (cleared in idle), the others sticky until their reset
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin read_pf <= 1'b0; write_pf <= 1'b0; check_pf <= 1'b0; code_pf <= 1'b0; read_ac <= 1'b0; write_ac <= 1'b0; end
    else begin
        if(rd_reset) read_pf <= 1'b0; else if(set_read_pf) read_pf <= 1'b1; else if(idle) read_pf <= 1'b0;
        if(wr_reset) write_pf <= 1'b0; else if(set_write_pf) write_pf <= 1'b1; else if(idle) write_pf <= 1'b0;
        if(exe_reset) check_pf <= 1'b0; else if(set_check_pf && ~check_cancelled) check_pf <= 1'b1;
        if(pr_reset) code_pf <= 1'b0; else if(set_code_pf) code_pf <= 1'b1;
        if(rd_reset) read_ac <= 1'b0; else if(acc_read_ac) read_ac <= 1'b1;
        if(wr_reset) write_ac <= 1'b0; else if(acc_write_ac) write_ac <= 1'b1;
    end
end
// (B5) a check in flight when exe_reset came: its result is dropped
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) check_cancelled <= 1'b0;
    else if(acc_check) check_cancelled <= 1'b0;
    else if(exe_reset && state != S_IDLE && current_type == T_CHECK) check_cancelled <= 1'b1;
end

always @(posedge clk) begin
    if(set_read_pf)  begin tlb_read_pf_cr2  <= linear; tlb_read_pf_error_code  <= pf_err; end
    if(set_write_pf) begin tlb_write_pf_cr2 <= linear; tlb_write_pf_error_code <= pf_err; end
    if(set_check_pf) begin tlb_check_pf_cr2 <= linear; tlb_check_pf_error_code <= pf_err; end
    if(set_code_pf)  begin tlb_code_pf_cr2  <= linear; tlb_code_pf_error_code  <= pf_err; end
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin pr_reset_waiting <= 1'b0; flushall_waiting <= 1'b0; end
    else begin
        if(pr_reset && state != S_IDLE) pr_reset_waiting <= 1'b1; else if(state == S_IDLE) pr_reset_waiting <= 1'b0;
        // (B6) defer a flush-all that is not done this cycle, whatever the reason
        if(flushall_now) flushall_waiting <= 1'b0; else if(tlbflushall_do) flushall_waiting <= 1'b1;
    end
end

//------------------------------------------------------------------------------ entry store updates
`ifdef TLB_LEAN
wire [3:0]  ins_set = look_set;         // (= linear[15:12]: an entry is written only outside IDLE, where look_a = linear)
`else
wire [3:0]  ins_set = linear[15:12];
`endif
// the entry arrays' write address: linear[15:12] in both (a different expression from the read address
// look_set, so they map to simple dual-port RAM32M, 6 bits per 4 LUTs, not single-port RAM at 1 bit per LUT)
wire [3:0]  ins_wset = linear[15:12];
`ifdef TLB_LEAN
wire [3:0]  ins_vld = v_eff;
`else
wire [3:0]  ins_vld = { val3[ins_set], val2[ins_set], val1[ins_set], val0[ins_set] };
`endif
wire [1:0]  ins_way = ~ins_vld[0] ? 2'd0 : ~ins_vld[1] ? 2'd1 : ~ins_vld[2] ? 2'd2 : ~ins_vld[3] ? 2'd3 : rr[ins_set];
wire [40:0] ins_entry = { linear[31:16], pte[31:12], pte[3], pte[4], pde[1] & pte[1], pde[2] & pte[2], rw };

always @(posedge clk) if(tlb_write) begin
    case(ins_way)
    2'd0: way0[ins_wset] <= ins_entry;
    2'd1: way1[ins_wset] <= ins_entry;
    2'd2: way2[ins_wset] <= ins_entry;
    default: way3[ins_wset] <= ins_entry;
    endcase
end

`ifdef TLB_LEAN
// one write per cycle at look_set: INVLPG (IDLE), the clean-entry drop (a *_CHECK state) and the fill
// (S_LOAD_PTE_END) are in different states; a flush-all only touches `stale`
wire [3:0] ins_dec = 4'b0001 << ins_way;
wire       v_we    = flushsingle_now || tlb_flush_way_on_rw_miss || tlb_write;
wire [3:0] v_new   = flushsingle_now ? (v_raw & ~{ t3, t2, t1, t0 }) :
                     tlb_flush_way_on_rw_miss ? (v_eff & ~{ h3, h2, h1, h0 }) :
                     (v_eff | ins_dec);
always @(posedge clk) begin
    if(v_we && ~flushall_now) vram[look_set] <= v_new;
    if(tlb_write && &ins_vld) rr[look_set] <= rr[look_set] + 2'd1;
end
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) stale <= 16'hFFFF;
    else if(flushall_now) stale <= 16'hFFFF;
    else if(tlb_write) stale[look_set] <= 1'b0;
end
`else
integer i;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        val0 <= 16'd0; val1 <= 16'd0; val2 <= 16'd0; val3 <= 16'd0;
        for(i = 0; i < 16; i = i + 1) rr[i] <= 2'd0;
    end
    else if(flushall_now) begin
        val0 <= 16'd0; val1 <= 16'd0; val2 <= 16'd0; val3 <= 16'd0;
    end
    else begin
        // INVLPG: every way of the set whose tag matches (valid or not)
        if(flushsingle_now) begin
            if(t0) val0[look_set] <= 1'b0;
            if(t1) val1[look_set] <= 1'b0;
            if(t2) val2[look_set] <= 1'b0;
            if(t3) val3[look_set] <= 1'b0;
        end
        // a write-intent lookup hitting a clean entry drops it
        if(tlb_flush_way_on_rw_miss) begin
            if(h0) val0[look_set] <= 1'b0;
            if(h1) val1[look_set] <= 1'b0;
            if(h2) val2[look_set] <= 1'b0;
            if(h3) val3[look_set] <= 1'b0;
        end
        if(tlb_write) begin
            case(ins_way)
            2'd0: val0[ins_set] <= 1'b1;
            2'd1: val1[ins_set] <= 1'b1;
            2'd2: val2[ins_set] <= 1'b1;
            default: val3[ins_set] <= 1'b1;
            endcase
            if(&ins_vld) rr[ins_set] <= rr[ins_set] + 2'd1;
        end
    end
end
`endif

// synthesis translate_off
wire _unused_ok = &{ 1'b0, tlbread_lock, tlbwrite_rmw, cr0_nw, cr3_pwt, cr3[11:5], cr3[2:0], 1'b0 };
// synthesis translate_on

// synthesis translate_off
integer quiet_t = 0;
integer snapc = 0;
always @(posedge clk) snapc <= snapc + 1;
always @(posedge clk) if(snapc > 5000000 && snapc < 5000012)
    $display("[tlb] SNAP %0t state %0d n %0d idle %b free %b wpost %b/%b | code_do %b acc_code %b code_pf %b tlbcode_do %b pr_reset %b/%b | rdo %b rdone %b wdo %b wdone %b | pg %b hit %b tv %b fault %b lin %h | mp_hold %b",
             $time, state, n_state, idle, idle_free, wpost, wpost_done, tlbcoderequest_do, acc_code, code_pf, tlbcode_do, pr_reset, pr_reset_waiting,
             dcacheread_do, dcacheread_done, dcachewrite_do, dcachewrite_done, cr0_pg, hit, translate_valid, fault, linear, mp_hold);
always @(posedge clk) begin
    quiet_t <= (state != n_state || dcacheread_done || dcachewrite_done) ? 0 : quiet_t + 1;
    if(quiet_t == 200000) $display("[tlb] QUIET: rdo %b rd_addr %h wdo %b | state %0d wpost %b wpost_done %b idle %b | code_do %b code_pf %b tlbcode_do %b pr_reset %b | check %b flush1 %b flushall %b/%b | mp_hold %b",
                                    dcacheread_do, dcacheread_address, dcachewrite_do, state, wpost, wpost_done, idle, tlbcoderequest_do, code_pf, tlbcode_do, pr_reset, tlbcheck_do, tlbflushsingle_do, tlbflushall_do, flushall_waiting, mp_hold);
end
always @(posedge clk) if($test$plusargs("tlbrd") && (tlbread_do || state == S_READ_CHECK || dcacheread_do))
    $display("[tlbrd] st %0d do %b addr %h acc %b | rdo %b raddr %h done %b data %h", state, tlbread_do, tlbread_address,
             acc_read, dcacheread_do, c_rd_addr, tlbread_done, tlbread_data);
// synthesis translate_on
endmodule
