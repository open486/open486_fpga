// cpu_memory: our memory unit (docs/MEMORY_UNIT_SPEC.md, docs/MEMPIPE.md); core 2 instantiates it.
//
//   core's mp_* port -> cpu_mpipe (TLB + dcache hits, one per cycle) -> dcache / write queue
//                          | slow requests (miss, walk, uncached, line-crossing, fault)
//                          +-> rd_split / wr_split -+
//                                                   +-> cpu_tlb -> cpu_dcache -+-> write queue -+
//   tlbcheck / flushes -----+      |  ^                |                +-> bus master -> avm_*
//   prefetcher -> code control ----+  |   dcache -> icache invalidations |
//        ^                            |                 v                |
//        +------ prefetch FIFO <--- cpu_icache --------- code reads -----+
//
// Every part is ours (hw/rtl/cpu/): the TLB / page walker, both caches, and in this file
// the memory pipe, the read / write splitting at 16-byte lines, the prefetcher (linear pointer + CS limit),
// the code-translation control, the prefetch FIFO, the 4-entry write queue, the dcache ->
// icache invalidation queue and the Avalon bus master. The handshakes between them are
// ao486's (a request is held by a small "hold" register until its done; the dcache write
// done reaches the TLB one cycle late), so the parts behave exactly as in ao486's unit.
//
// Deliberate differences from ao486's memory unit, besides those of the TLB and caches:
//  - B1: the CS limit arithmetic uses 33 bits (a flat 4 GB code segment entered at EIP 0
//    no longer gets an immediate limit fault);
//  - B15: the code-translation control drops its cached translation on any TLB flush;
//  - B7 (also ao486 patch 0024): dcache_busy covers a write still on the bus.

module cpu_memory(
    input               clk,
    input               rst_n,
    input       [1:0]   read_cpl,               // the privilege level of the pipe's loads and stores
    input       [1:0]   write_cpl,
    input               tlbcheck_do,
    output              tlbcheck_done,
    output              tlbcheck_page_fault,
    input       [31:0]  tlbcheck_address,
    input               tlbcheck_rw,
    output              dcache_busy,
    input               tlbflushsingle_do,
    output              tlbflushsingle_done,
    input       [31:0]  tlbflushsingle_address,
    input               tlbflushall_do,
    input               invdcode_do,
    output              invdcode_done,
    input               invddata_do,
    output              invddata_done,
    input               wbinvddata_do,
    output              wbinvddata_done,
    input       [1:0]   prefetch_cpl,
    input       [31:0]  prefetch_eip,
    input       [63:0]  cs_cache,
    input               cr0_pg,
    input               cr0_wp,
    input               cr0_am,
    input               cr0_cd,
    input               cr0_nw,
    input               acflag,
    input       [31:0]  cr3,
    input               prefetchfifo_accept_do,
    output      [67:0]  prefetchfifo_accept_data,
    output              prefetchfifo_accept_empty,
    input               pipeline_after_read_empty,
    input               pipeline_after_prefetch_empty,
    output      [31:0]  tlb_code_pf_cr2,
    output      [15:0]  tlb_code_pf_error_code,
    output      [31:0]  tlb_check_pf_cr2,
    output      [15:0]  tlb_check_pf_error_code,
    output      [31:0]  tlb_write_pf_cr2,
    output      [15:0]  tlb_write_pf_error_code,
    output      [31:0]  tlb_read_pf_cr2,
    output      [15:0]  tlb_read_pf_error_code,
    input               pr_reset,
    input               exe_reset,
    input               wr_reset,
    output reg  [31:0]  avm_address,
    output reg  [31:0]  avm_writedata,
    output reg  [3:0]   avm_byteenable,
    output reg  [2:0]   avm_burstcount,
    output reg          avm_write,
    output reg          avm_read,
    input               avm_waitrequest,
    input               avm_readdatavalid,
    input       [31:0]  avm_readdata,
    // (docs/MEMPIPE.md) the memory pipe's port: one load or store per cycle, in order - the core's only data port
    input               mp_req,
    input               mp_wr,
    input       [31:0]  mp_addr,
    input       [3:0]   mp_len,
    input       [31:0]  mp_wdata,
    input               mp_slow,
    input               mp_rmw,             // a read-modify-write's load (write permission needed)
    input               mp_flush,
    input       [31:0]  mp_la,              // the next store (look-ahead: its TLB lookup is registered for the verdict)
    input       [3:0]   mp_la_len,
    input       [1:0]   mp_la_cpl,
    input       [31:0]  mp_sa,              // the store on the lines (W's registers)
    input       [3:0]   mp_sa_len,
    input       [1:0]   mp_sa_cpl,
    output              mp_acc,
    output              mp_st_fast,
    output              mp_ld_done,
    output      [63:0]  mp_ld_data,
    output              mp_ld_pf,
    output              mp_ld_ac,
    output              mp_st_done,
    output              mp_st_pf,
    output              mp_st_ac,
    output              mp_busy,
    output              mp_orph             // (core 3) an orphaned slow read is under way
);
//==============================================================================
// the read / write requests as the TLB sees them: the memory pipe's slow requests
//==============================================================================
wire        e_read_do, e_read_lock, e_read_rmw, e_write_do, e_write_lock, e_write_rmw, e_rd_reset;
wire [1:0]  e_read_cpl, e_write_cpl;
wire [31:0] e_read_address, e_write_address, e_write_data;
wire [3:0]  e_read_length;
wire [2:0]  e_write_length;
wire        e_read_done, e_write_done, e_write_page_fault, e_write_ac_fault;
reg         e_read_page_fault, e_read_ac_fault;
wire [63:0] e_read_data;
wire        p_read_do, p_write_do, p_rd_reset;
wire [1:0]  p_read_cpl, p_write_cpl;
wire [31:0] p_read_address, p_write_address, p_write_data;
wire [3:0]  p_read_length;
wire [2:0]  p_write_length;
assign e_read_do = p_read_do;   assign e_read_address = p_read_address;   assign e_read_length = p_read_length;
assign e_read_cpl = p_read_cpl; assign e_read_lock = 1'b0;                assign e_read_rmw = 1'b0;
assign e_write_do = p_write_do; assign e_write_address = p_write_address; assign e_write_length = p_write_length;
assign e_write_cpl = p_write_cpl; assign e_write_data = p_write_data;     assign e_write_lock = 1'b0; assign e_write_rmw = 1'b0;
// (the pipe clears a slow load's sticky fault itself)
assign e_rd_reset = p_rd_reset;


//==============================================================================
// read splitting (16-byte lines): part 1, then part 2 at the next line
//==============================================================================
localparam [1:0] SP_IDLE = 2'd0, SP_FIRST = 2'd1, SP_SECOND = 2'd2;

wire        tlbread_done, tlbread_page_fault, tlbread_ac_fault, tlbread_retry;
wire [63:0] tlbread_data;
reg         tlbread_do;
reg  [31:0] tlbread_address;
reg  [3:0]  tlbread_length;

reg  [1:0]  rs_state;
reg  [55:0] rs_buffer;
reg  [3:0]  rs_len2;
reg  [31:0] rs_addr2;
reg         rs_reset_waiting;
reg         read_done_r;
reg  [63:0] read_data_r;
// a read within one line is done the cycle the TLB reports it (the requester holds e_read_do and
// waits for e_read_done, as for writes): no second register stage; a line-crossing read's merged
// result is registered
wire        rd_now = rs_state == SP_FIRST && tlbread_done && rs_len2 == 4'd0 && ~tlbread_page_fault && ~tlbread_ac_fault &&
                     ~e_rd_reset && ~rs_reset_waiting;
assign e_read_done = read_done_r | rd_now;
assign e_read_data = rd_now ? tlbread_data : read_data_r;

wire [4:0]  rs_left = 5'd16 - { 1'b0, e_read_address[3:0] };
wire [3:0]  rs_len1 = (rs_left >= { 1'b0, e_read_length }) ? e_read_length : rs_left[3:0];

always @(*) begin
    tlbread_do = 1'b0; tlbread_address = e_read_address; tlbread_length = rs_len1;
    case(rs_state)
    SP_IDLE:   tlbread_do = e_read_do && ~read_done_r && ~e_rd_reset && ~e_read_page_fault && ~e_read_ac_fault;
    SP_FIRST:  tlbread_do = 1'b1;
    default:   begin tlbread_do = 1'b1; tlbread_address = rs_addr2; tlbread_length = rs_len2; end
    endcase
end

// part 2's bytes go above part 1's: merged = { part2, part1 (length_1 bytes) }
reg [63:0] rs_merge_v;
always @(*) begin
    case(rs_len1[2:0])
    3'd1:    rs_merge_v = { tlbread_data[55:0], rs_buffer[7:0] };
    3'd2:    rs_merge_v = { tlbread_data[47:0], rs_buffer[15:0] };
    3'd3:    rs_merge_v = { tlbread_data[39:0], rs_buffer[23:0] };
    3'd4:    rs_merge_v = { tlbread_data[31:0], rs_buffer[31:0] };
    3'd5:    rs_merge_v = { tlbread_data[23:0], rs_buffer[39:0] };
    3'd6:    rs_merge_v = { tlbread_data[15:0], rs_buffer[47:0] };
    default: rs_merge_v = { tlbread_data[7:0],  rs_buffer[55:0] };
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        rs_state <= SP_IDLE; rs_buffer <= 56'd0; rs_len2 <= 4'd0; rs_addr2 <= 32'd0; rs_reset_waiting <= 1'b0;
        read_done_r <= 1'b0; read_data_r <= 64'd0; e_read_page_fault <= 1'b0; e_read_ac_fault <= 1'b0;
    end
    else begin
        if(e_rd_reset && rs_state != SP_IDLE) rs_reset_waiting <= 1'b1; else if(rs_state == SP_IDLE) rs_reset_waiting <= 1'b0;
        if(e_rd_reset) e_read_page_fault <= 1'b0; else if(tlbread_page_fault && ~rs_reset_waiting) e_read_page_fault <= 1'b1;
        if(e_rd_reset) e_read_ac_fault   <= 1'b0; else if(tlbread_ac_fault   && ~rs_reset_waiting) e_read_ac_fault   <= 1'b1;
        case(rs_state)
        SP_IDLE: begin
            read_done_r <= 1'b0;
            rs_len2  <= e_read_length - rs_len1;
            rs_addr2 <= { e_read_address[31:4], 4'd0 } + 32'd16;
            if(tlbread_do) rs_state <= SP_FIRST;
        end
        SP_FIRST: begin
            if(tlbread_page_fault || tlbread_ac_fault || (tlbread_retry && (rs_reset_waiting || mp_orph))) rs_state <= SP_IDLE;
            if(tlbread_retry && mp_orph && ~rs_reset_waiting) read_done_r <= 1'b1;   // (core 3: an orphan's retry ends it, unseen)
            if(tlbread_page_fault || tlbread_ac_fault || (tlbread_retry && (rs_reset_waiting || mp_orph))) ;
            else if(tlbread_done && rs_len2 != 4'd0) begin rs_buffer <= tlbread_data[55:0]; rs_state <= SP_SECOND; end
            else if(tlbread_done) rs_state <= SP_IDLE;      // (done now: rd_now)
        end
        default: begin
            if(tlbread_page_fault || tlbread_ac_fault || tlbread_done || (tlbread_retry && (rs_reset_waiting || mp_orph))) rs_state <= SP_IDLE;
            if(tlbread_retry && mp_orph && ~rs_reset_waiting) read_done_r <= 1'b1;
            if(tlbread_done && ~e_rd_reset && ~rs_reset_waiting) begin read_done_r <= 1'b1; read_data_r <= rs_merge_v; end
        end
        endcase
    end
end
wire _rs_unused = &{ 1'b0, e_read_lock, 1'b0 };

//==============================================================================
// write splitting
//==============================================================================
wire        tlbwrite_done, tlbwrite_page_fault, tlbwrite_ac_fault, tlb_write_posted;
reg         tlbwrite_do;
reg  [31:0] tlbwrite_address, tlbwrite_data;
reg  [2:0]  tlbwrite_length;

reg  [1:0]  ws_state;
reg  [23:0] ws_buffer;
reg  [2:0]  ws_len2;
reg  [31:0] ws_addr2;
reg         ws_reset_waiting, ws_pf, ws_ac;
reg         write_done_c;
assign e_write_done       = write_done_c;
assign e_write_page_fault = tlbwrite_page_fault || ws_pf;
assign e_write_ac_fault   = tlbwrite_ac_fault || ws_ac;

wire [4:0]  ws_left = 5'd16 - { 1'b0, e_write_address[3:0] };
wire [2:0]  ws_len1 = (ws_left >= { 2'b00, e_write_length }) ? e_write_length : ws_left[2:0];

always @(*) begin
    tlbwrite_do = 1'b0; tlbwrite_address = e_write_address; tlbwrite_length = ws_len1; tlbwrite_data = e_write_data;
    write_done_c = 1'b0;
    case(ws_state)
    SP_IDLE:  tlbwrite_do = e_write_do && ~wr_reset && ~e_write_page_fault && ~e_write_ac_fault;
    SP_FIRST: begin
        tlbwrite_do = 1'b1;
        if(~(tlbwrite_page_fault || tlbwrite_ac_fault) && tlbwrite_done && ws_len2 == 3'd0 && ~ws_reset_waiting) write_done_c = 1'b1;
    end
    default: begin
        tlbwrite_do = 1'b1; tlbwrite_address = ws_addr2; tlbwrite_length = ws_len2; tlbwrite_data = { 8'd0, ws_buffer };
        if(tlbwrite_done && ~ws_reset_waiting) write_done_c = 1'b1;
    end
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        ws_state <= SP_IDLE; ws_buffer <= 24'd0; ws_len2 <= 3'd0; ws_addr2 <= 32'd0; ws_reset_waiting <= 1'b0; ws_pf <= 1'b0; ws_ac <= 1'b0;
    end
    else begin
        if(wr_reset && ws_state != SP_IDLE) ws_reset_waiting <= 1'b1; else if(ws_state == SP_IDLE) ws_reset_waiting <= 1'b0;
        if(wr_reset) ws_pf <= 1'b0; else if(tlbwrite_page_fault && ~ws_reset_waiting) ws_pf <= 1'b1;
        if(wr_reset) ws_ac <= 1'b0; else if(tlbwrite_ac_fault   && ~ws_reset_waiting) ws_ac <= 1'b1;
        case(ws_state)
        SP_IDLE: begin
            ws_buffer <= (ws_len1 == 3'd1) ? e_write_data[31:8] : (ws_len1 == 3'd2) ? { 8'd0, e_write_data[31:16] } : { 16'd0, e_write_data[31:24] };
            ws_len2   <= e_write_length - ws_len1;
            ws_addr2  <= { e_write_address[31:4], 4'd0 } + 32'd16;
            if(tlbwrite_do) ws_state <= SP_FIRST;
        end
        SP_FIRST: begin
            if(tlbwrite_page_fault || tlbwrite_ac_fault) ws_state <= SP_IDLE;
            else if(tlbwrite_done && ws_len2 != 3'd0) ws_state <= SP_SECOND;
            else if(tlbwrite_done) ws_state <= SP_IDLE;
        end
        default: if(tlbwrite_page_fault || tlbwrite_ac_fault || tlbwrite_done) ws_state <= SP_IDLE;
        endcase
    end
end
wire _ws_unused = &{ 1'b0, e_write_rmw, 1'b0 };

//==============================================================================
// prefetcher: linear pointer and CS limit (33 bits: B1)
//==============================================================================
wire        prefetched_do;
wire [4:0]  prefetched_length;
reg  [31:0] pf_linear;
reg  [32:0] pf_limit;
reg         pf_limit_signaled;
wire [31:0] cs_base  = { cs_cache[63:56], cs_cache[39:16] };
wire [31:0] cs_limit = cs_cache[55] ? { cs_cache[51:48], cs_cache[15:0], 12'hFFF } : { 12'd0, cs_cache[51:48], cs_cache[15:0] };
wire [4:0]  prefetch_length = (pf_limit > 33'd16) ? 5'd16 : pf_limit[4:0];
wire [4:0]  pf_step = (pf_limit < { 28'd0, prefetched_length }) ? pf_limit[4:0] : prefetched_length;
wire        prefetchfifo_signal_limit_do = pf_limit == 33'd0 && ~pf_limit_signaled;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin pf_linear <= 32'hFFFFFFF0; pf_limit <= 33'd16; pf_limit_signaled <= 1'b0; end
    else if(pr_reset) begin
        pf_linear <= cs_base + prefetch_eip;
        pf_limit  <= (cs_limit >= prefetch_eip) ? { 1'b0, cs_limit } - { 1'b0, prefetch_eip } + 33'd1 : 33'd0;
        pf_limit_signaled <= 1'b0;
    end
    else begin
        if(prefetched_do) begin pf_linear <= pf_linear + { 27'd0, pf_step }; pf_limit <= pf_limit - { 28'd0, pf_step }; end
        if(prefetchfifo_signal_limit_do) pf_limit_signaled <= 1'b1;
    end
end

//==============================================================================
// code translation control: one cached translation, re-asked at a page crossing, a TLB flush
// (B15), or a prefetch reset that comes with a new CPL (the U/S check). It is kept across other
// prefetch resets (a jump within the page: no 3-cycle TLB request before the icache read) and
// while the FIFO is full (fetching only pauses). Stale bytes cannot follow a reset: the icache
// drops a fetch still in flight (reset_waiting).
//==============================================================================
wire        tlbcode_do, tlbcode_cache_disable;
wire [31:0] tlbcode_linear, tlbcode_physical;
wire [4:0]  prefetchfifo_used;
reg         pc_state;                         // 0: ask the TLB, 1: fetch through the icache
reg  [31:0] pc_linear, pc_physical;
reg         pc_cd;
reg  [1:0]  pc_cpl;
wire [12:0] pc_left   = 13'd4096 - { 1'b0, pf_linear[11:0] };
wire [4:0]  pc_length = (pc_left < { 8'd0, prefetch_length }) ? pc_left[4:0] : prefetch_length;
wire        pc_offset = pf_linear[31:12] == pc_linear[31:12] && pf_linear[11:0] != pc_linear[11:0];
wire        pc_cross  = pf_linear[31:12] != pc_linear[31:12];
wire        pc_flush  = tlbflushall_do || (tlbflushsingle_do && tlbflushsingle_done);
wire        tlbcoderequest_do = ~pc_state && ~pr_reset && prefetch_length != 5'd0 && prefetchfifo_used < 5'd3;
// (fast restart) a prefetch reset to a target in the page of the cached translation (same CPL, no TLB flush, within
// the CS limit) starts its icache read in the reset cycle - from cs_base + prefetch_eip directly - instead of a cycle
// later from pf_linear: one cycle less on every fetch restart (BTB-predicted branches, D / W redirects)
// (v2, cheap) it asks for the rest of the target's 16-byte icache line only (a line never crosses a page: no page
// arithmetic) and only when that whole line is within the CS limit (the limit's 16-byte block at least two above
// EIP's: a compare, no subtraction);
// anything else - a target near the limit, another page, a new CPL - takes the normal path a cycle later
wire [31:0] pr_lin    = cs_base + prefetch_eip;
wire [4:0]  pr_len    = 5'd16 - { 1'b0, pr_lin[3:0] };
// (~pc_cross: the old stream's pointer already crossed a page - pc_state drops in this cycle and the TLB is asked
//  for pf_linear next, which would fetch the fast fetch's bytes a second time; found by lockstep real 5 / sys 3)
wire        pr_fast   = pr_reset && pc_state && ~pc_cross && prefetch_cpl == pc_cpl && ~pc_flush && pr_lin[31:12] == pc_linear[31:12] &&
                        { 1'b0, cs_limit[31:4] } > { 1'b0, prefetch_eip[31:4] } + 29'd1;   // (limit >= eip + 17: the fetch ends <= eip + 15)
reg         icacheread_do;
reg  [31:0] icacheread_address;
reg         icacheread_cache_disable;
always @(*) begin
    icacheread_do = 1'b0; icacheread_address = 32'd0; icacheread_cache_disable = 1'b0;
    if(~pc_state) begin
        if(tlbcoderequest_do && tlbcode_do) begin icacheread_do = 1'b1; icacheread_address = tlbcode_physical; icacheread_cache_disable = tlbcode_cache_disable; end
    end
    else begin
        icacheread_do = pr_fast || ~(pc_cross || pr_reset || pc_flush || prefetchfifo_used >= 5'd8);
        icacheread_address = pr_fast ? { pc_physical[31:12], pr_lin[11:0] } : pc_offset ? { pc_physical[31:12], pf_linear[11:0] } : pc_physical;
        icacheread_cache_disable = pc_cd;
    end
end
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin pc_state <= 1'b0; pc_linear <= 32'd0; pc_physical <= 32'd0; pc_cd <= 1'b0; pc_cpl <= 2'd0; end
    else if(~pc_state) begin
        if(tlbcoderequest_do && tlbcode_do) begin pc_linear <= tlbcode_linear; pc_physical <= tlbcode_physical; pc_cd <= tlbcode_cache_disable; pc_cpl <= prefetch_cpl; pc_state <= 1'b1; end
    end
    else begin
        if(pc_cross || (pr_reset && prefetch_cpl != pc_cpl) || pc_flush) pc_state <= 1'b0;
        if(pc_offset) begin pc_linear <= { pc_linear[31:12], pf_linear[11:0] }; pc_physical <= { pc_physical[31:12], pf_linear[11:0] }; end
    end
end

//==============================================================================
// prefetch FIFO: 16 entries of { len_hi, data_hi, len_lo, data_lo }; the high half is
// handed out after the low half
//==============================================================================
wire         prefetchfifo_write_do, prefetchfifo_signal_pf_do;
wire [135:0] prefetchfifo_write_data;
reg  [135:0] pq [0:15];
reg  [3:0]   pq_rd, pq_wr;
reg  [4:0]   pq_n;
reg          pq_second;
reg  [67:0]  pq_hi;
wire [135:0] pq_head = pq[pq_rd];
wire         pq_empty = pq_n == 5'd0;
wire         pq_wreq  = prefetchfifo_write_do || prefetchfifo_signal_limit_do || prefetchfifo_signal_pf_do;
wire [135:0] pq_wdata = prefetchfifo_signal_limit_do ? { 4'd0, 64'd0, 4'd15, 64'd0 } :
                        prefetchfifo_signal_pf_do    ? { 4'd0, 64'd0, 4'd14, 64'd0 } : prefetchfifo_write_data;
wire         pq_pop   = prefetchfifo_accept_do && ~pq_second && ~pq_empty;
wire         pq_push  = pq_wreq && (pq_n != 5'd16 || pq_pop);
assign prefetchfifo_used         = pq_n;
assign prefetchfifo_accept_data  = pq_second ? pq_hi : pq_head[67:0];
assign prefetchfifo_accept_empty = pq_empty && ~pq_second;
always @(posedge clk) if(pq_push && ~pr_reset) pq[pq_wr] <= pq_wdata;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin pq_rd <= 4'd0; pq_wr <= 4'd0; pq_n <= 5'd0; pq_second <= 1'b0; pq_hi <= 68'd0; end
    else if(pr_reset) begin pq_rd <= 4'd0; pq_wr <= 4'd0; pq_n <= 5'd0; pq_second <= 1'b0; end
    else begin
        if(pq_push) pq_wr <= pq_wr + 4'd1;
        if(pq_pop)  pq_rd <= pq_rd + 4'd1;
        pq_n <= pq_n + { 4'd0, pq_push } - { 4'd0, pq_pop };
        if(prefetchfifo_accept_do && ~pq_second) pq_hi <= pq_head[135:68];
        if(prefetchfifo_accept_do && ~pq_second && pq_head[135:132] != 4'd0 && ~pq_empty) pq_second <= 1'b1;
        else if(prefetchfifo_accept_do && pq_second) pq_second <= 1'b0;
    end
end

//==============================================================================
// TLB
//==============================================================================
wire        dcacheread_do, dcacheread_cache_disable;
wire [3:0]  dcacheread_length;
wire [31:0] dcacheread_address;
wire        dcachewrite_do, dcachewrite_cache_disable, dcachewrite_write_through;
wire [2:0]  dcachewrite_length;
wire [31:0] dcachewrite_address, dcachewrite_data;
wire        t_dcacheread_done, t_dcachewrite_done;           // as the TLB sees them
wire        d_dcachewrite_done;                               // (the dcache's own, a cycle earlier)
wire [63:0] t_dcacheread_data;

cpu_tlb tlb_inst(
    .clk(clk), .rst_n(rst_n),
    .pr_reset(pr_reset), .rd_reset(e_rd_reset), .exe_reset(exe_reset), .wr_reset(wr_reset),
    .cr0_pg(cr0_pg), .cr0_wp(cr0_wp), .cr0_am(cr0_am), .cr0_cd(cr0_cd), .cr0_nw(cr0_nw), .acflag(acflag), .cr3(cr3),
    .pipeline_after_read_empty(pipeline_after_read_empty), .pipeline_after_prefetch_empty(pipeline_after_prefetch_empty),
    .tlb_code_pf_cr2(tlb_code_pf_cr2), .tlb_code_pf_error_code(tlb_code_pf_error_code),
    .tlb_check_pf_cr2(tlb_check_pf_cr2), .tlb_check_pf_error_code(tlb_check_pf_error_code),
    .tlb_write_pf_cr2(tlb_write_pf_cr2), .tlb_write_pf_error_code(tlb_write_pf_error_code),
    .tlb_read_pf_cr2(tlb_read_pf_cr2), .tlb_read_pf_error_code(tlb_read_pf_error_code),
    .tlbflushsingle_do(tlbflushsingle_do), .tlbflushsingle_done(tlbflushsingle_done), .tlbflushsingle_address(tlbflushsingle_address),
    .tlbflushall_do(tlbflushall_do),
    .tlbread_do(tlbread_do), .tlbread_done(tlbread_done), .tlbread_page_fault(tlbread_page_fault), .tlbread_ac_fault(tlbread_ac_fault),
    .tlbread_retry(tlbread_retry), .tlbread_cpl(e_read_cpl), .tlbread_address(tlbread_address), .tlbread_length(tlbread_length),
    .tlbread_length_full(e_read_length), .tlbread_lock(e_read_lock), .tlbread_rmw(e_read_rmw), .tlbread_data(tlbread_data),
    .tlbwrite_do(tlbwrite_do), .tlbwrite_done(tlbwrite_done), .tlb_write_posted(tlb_write_posted),
    .tlbwrite_page_fault(tlbwrite_page_fault), .tlbwrite_ac_fault(tlbwrite_ac_fault), .tlbwrite_cpl(e_write_cpl),
    .tlbwrite_address(tlbwrite_address), .tlbwrite_length(tlbwrite_length), .tlbwrite_length_full(e_write_length),
    .tlbwrite_lock(e_write_lock), .tlbwrite_rmw(e_write_rmw), .tlbwrite_data(tlbwrite_data),
    .tlbcheck_do(tlbcheck_do), .tlbcheck_done(tlbcheck_done), .tlbcheck_page_fault(tlbcheck_page_fault),
    .tlbcheck_address(tlbcheck_address), .tlbcheck_rw(tlbcheck_rw),
    .dcacheread_do(dcacheread_do), .dcacheread_done(t_dcacheread_done), .dcacheread_length(dcacheread_length),
    .dcacheread_cache_disable(dcacheread_cache_disable), .dcacheread_address(dcacheread_address), .dcacheread_data(t_dcacheread_data),
    .dcachewrite_do(dcachewrite_do), .dcachewrite_done(t_dcachewrite_done), .dcachewrite_length(dcachewrite_length),
    .dcachewrite_cache_disable(dcachewrite_cache_disable), .dcachewrite_address(dcachewrite_address),
    .dcachewrite_write_through(dcachewrite_write_through), .dcachewrite_data(dcachewrite_data),
    .tlbcoderequest_do(tlbcoderequest_do), .tlbcoderequest_address(pf_linear), .tlbcoderequest_su(prefetch_cpl == 2'd3),
    .tlbcode_do(tlbcode_do), .tlbcode_linear(tlbcode_linear), .tlbcode_physical(tlbcode_physical), .tlbcode_cache_disable(tlbcode_cache_disable),
    .prefetchfifo_signal_pf_do(prefetchfifo_signal_pf_do),
    .dcachewrite_done_now(d_dcachewrite_done),
    .mpl_a(mpl_a), .mpl_pages(mpl_pages), .mpl_hits(mpl_hits), .mpl_hit(mpl_hit), .mpl_dirty(mpl_dirty), .mpl_rw(mpl_rw),
    .mpl_su(mpl_su), .mpl_pcd(mpl_pcd), .mpl_page(mpl_page),
    .mpw_a(mpw_a), .mpw_hit(mpw_hit), .mpw_dirty(mpw_dirty), .mpw_rw(mpw_rw), .mpw_su(mpw_su),
    .mp_hold(mp_hold), .mp_hold_c(mp_hold_c), .tlb_free(tlb_free), .tlb_want(tlb_want)
);

//==============================================================================
// the memory pipe: cpu_mpipe.v, docs/MEMPIPE.md
//==============================================================================
wire [31:0] mpl_a, mpw_a;
wire [79:0] mpl_pages, p_fast_pages;
wire [3:0]  mpl_hits, p_fast_hits, p_pre_off;
wire        mpl_hit, mpl_dirty, mpl_rw, mpl_su, mpl_pcd, mpw_hit, mpw_dirty, mpw_rw, mpw_su, tlb_free, tlb_want;
wire [19:0] mpl_page;
wire        mp_hold, mp_hold_c, p_pre_do, p_slow, p_d_ld, p_d_st, p_d_ld_hit, p_d_st_done, p_d_qgood;
wire [7:0]  p_pre_index, p_d_idx;
wire [63:0] p_d_rdata;
wire [31:0] p_d_st_paddr, p_d_st_data;
wire [2:0]  p_d_st_len;
wire        a_req, a_wr, a_slow, a_acc, a_st_fast, a_ld_done, a_ld_pf, a_ld_ac, a_st_done, a_st_pf, a_st_ac;
wire [31:0] a_addr, a_wdata;
wire [3:0]  a_len;
wire [1:0]  a_cpl;
wire [63:0] a_ld_data;
// the core drives the pipe directly on the mp_* ports
assign a_req = mp_req; assign a_wr = mp_wr; assign a_addr = mp_addr; assign a_len = mp_len; assign a_wdata = mp_wdata;
assign a_cpl = mp_wr ? write_cpl : read_cpl; assign a_slow = mp_slow;
assign mp_acc = a_acc; assign mp_st_fast = a_st_fast; assign mp_ld_done = a_ld_done; assign mp_ld_data = a_ld_data;
assign mp_ld_pf = a_ld_pf; assign mp_ld_ac = a_ld_ac; assign mp_st_done = a_st_done; assign mp_st_pf = a_st_pf; assign mp_st_ac = a_st_ac;
cpu_mpipe mpipe(
    .clk(clk), .rst_n(rst_n),
    .req(a_req), .wr(a_wr), .addr(a_addr), .len(a_len), .cpl(a_cpl), .wdata(a_wdata),
    .slow_only(a_slow), .rmw(mp_rmw), .flush(mp_flush),
    .la(mp_la), .la_len(mp_la_len), .la_cpl(mp_la_cpl), .la_slow(1'b0),
    .sa(mp_sa), .sa_len(mp_sa_len), .sa_cpl(mp_sa_cpl),
    .acc(a_acc), .st_fast(a_st_fast), .ld_done(a_ld_done), .ld_data(a_ld_data), .ld_pf(a_ld_pf), .ld_ac(a_ld_ac),
    .st_done(a_st_done), .st_pf(a_st_pf), .st_ac(a_st_ac), .busy(mp_busy), .slow(p_slow),
    .cr0_pg(cr0_pg), .cr0_wp(cr0_wp), .cr0_am(cr0_am), .acflag(acflag),
    .mpl_a(mpl_a), .mpl_pages(mpl_pages), .mpl_hits(mpl_hits), .mpl_hit(mpl_hit), .mpl_dirty(mpl_dirty), .mpl_rw(mpl_rw),
    .mpl_su(mpl_su), .mpl_pcd(mpl_pcd), .mpl_page(mpl_page),
    .mpw_a(mpw_a), .mpw_hit(mpw_hit), .mpw_dirty(mpw_dirty), .mpw_rw(mpw_rw), .mpw_su(mpw_su),
    .mp_hold(mp_hold), .mp_hold_c(mp_hold_c), .tlb_free(tlb_free), .tlb_want(tlb_want),
    .pre_do(p_pre_do), .pre_index(p_pre_index), .pre_off(p_pre_off), .fast_pages(p_fast_pages), .fast_hits(p_fast_hits),
    .d_ld(p_d_ld), .d_st(p_d_st), .d_idx(p_d_idx), .d_ld_hit(p_d_ld_hit), .d_rdata(p_d_rdata),
    .d_st_paddr(p_d_st_paddr), .d_st_len(p_d_st_len), .d_st_data(p_d_st_data), .d_st_done(p_d_st_done), .d_qgood(p_d_qgood),
    .o_read_do(p_read_do), .o_read_address(p_read_address), .o_read_length(p_read_length), .o_read_cpl(p_read_cpl),
    .o_read_done(e_read_done), .o_read_data(e_read_data), .o_read_pf(e_read_page_fault), .o_read_ac(e_read_ac_fault),
    .o_write_do(p_write_do), .o_write_address(p_write_address), .o_write_length(p_write_length), .o_write_cpl(p_write_cpl),
    .o_write_data(p_write_data), .o_write_done(e_write_done), .o_write_pf(e_write_page_fault), .o_write_ac(e_write_ac_fault),
    .o_rd_reset(p_rd_reset), .o_orph(mp_orph)
);
// (the dcache's pre-read and page compares are the pipe's; the pipe's slow requests take the plain read)
wire _ppo_unused = &{ 1'b0, p_pre_off, 1'b0 };

//==============================================================================
// TLB -> dcache: requests held until done; the write done reaches the TLB a cycle late
//==============================================================================
reg         dr_held;  reg [3:0] dr_len; reg dr_cd; reg [31:0] dr_addr;
wire        d_dcacheread_done;
wire [63:0] d_dcacheread_data;
wire        d_rd_do   = dcacheread_do || dr_held;
wire [31:0] d_rd_addr = dcacheread_do ? dcacheread_address : dr_addr;
wire [3:0]  d_rd_len  = dcacheread_do ? dcacheread_length : dr_len;
wire        d_rd_cd   = dcacheread_do ? dcacheread_cache_disable : dr_cd;
assign t_dcacheread_done = d_dcacheread_done;
assign t_dcacheread_data = d_dcacheread_data;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin dr_held <= 1'b0; dr_len <= 4'd0; dr_cd <= 1'b0; dr_addr <= 32'd0; end
    else if(dcacheread_do && ~d_dcacheread_done) begin dr_held <= 1'b1; dr_len <= dcacheread_length; dr_cd <= dcacheread_cache_disable; dr_addr <= dcacheread_address; end
    else if(d_dcacheread_done) dr_held <= 1'b0;
end

reg         dw_held, dw_done_d; reg [2:0] dw_len; reg dw_cd, dw_wt; reg [31:0] dw_addr, dw_data;
wire        d_wr_do   = dcachewrite_do || dw_held;
wire [31:0] d_wr_addr = dcachewrite_do ? dcachewrite_address : dw_addr;
wire [2:0]  d_wr_len  = dcachewrite_do ? dcachewrite_length : dw_len;
wire        d_wr_cd   = dcachewrite_do ? dcachewrite_cache_disable : dw_cd;
wire        d_wr_wt   = dcachewrite_do ? dcachewrite_write_through : dw_wt;
wire [31:0] d_wr_data = dcachewrite_do ? dcachewrite_data : dw_data;
assign t_dcachewrite_done = dw_done_d;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin dw_held <= 1'b0; dw_done_d <= 1'b0; dw_len <= 3'd0; dw_cd <= 1'b0; dw_wt <= 1'b0; dw_addr <= 32'd0; dw_data <= 32'd0; end
    else begin
        dw_done_d <= d_dcachewrite_done;
        if(dcachewrite_do && ~d_dcachewrite_done && ~dw_done_d) begin
            dw_held <= 1'b1; dw_len <= dcachewrite_length; dw_cd <= dcachewrite_cache_disable; dw_wt <= dcachewrite_write_through;
            dw_addr <= dcachewrite_address; dw_data <= dcachewrite_data;
        end
        else if(d_dcachewrite_done) dw_held <= 1'b0;
    end
end

//==============================================================================
// dcache
//==============================================================================
wire         readline_do, readburst_do, writeburst_do, dc_writeline_do, dcachetoicache_write_do;
wire [31:0]  readline_address, readburst_address, writeburst_address, dc_writeline_address, dcachetoicache_write_address;
wire [1:0]   readburst_dword_length, writeburst_dword_length;
wire [3:0]   readburst_byte_length, writeburst_byteenable_0, writeburst_byteenable_1;
wire [55:0]  writeburst_data;
wire [127:0] dc_writeline_line;
wire         readline_done, readburst_done;               // to the dcache (held requests: see below)
wire [127:0] readline_line;
wire [95:0]  readburst_data;
wire         wq_full, wq_empty;
wire         dcache_busy_c;

cpu_dcache dcache_inst(
    .clk(clk), .rst_n(rst_n),
    .dcacheread_do(d_rd_do), .dcacheread_done(d_dcacheread_done), .dcacheread_length(d_rd_len),
    .dcacheread_cache_disable(d_rd_cd), .dcacheread_address(d_rd_addr), .dcacheread_data(d_dcacheread_data),
    .dcachewrite_do(d_wr_do), .dcachewrite_done(d_dcachewrite_done), .dcachewrite_length(d_wr_len),
    .dcachewrite_cache_disable(d_wr_cd), .dcachewrite_address(d_wr_addr), .dcachewrite_write_through(d_wr_wt), .dcachewrite_data(d_wr_data),
    .readline_do(readline_do), .readline_done(readline_done), .readline_address(readline_address), .readline_line(readline_line),
    .readburst_do(readburst_do), .readburst_done(readburst_done), .readburst_address(readburst_address),
    .readburst_dword_length(readburst_dword_length), .readburst_byte_length(readburst_byte_length), .readburst_data(readburst_data),
    .writeline_do(dc_writeline_do), .writeline_done(1'b0), .writeline_address(dc_writeline_address), .writeline_line(dc_writeline_line),
    .writeburst_do(writeburst_do), .writeburst_done(1'b0), .writeburst_full(wq_full), .writeburst_empty(wq_empty),
    .writeburst_address(writeburst_address), .writeburst_dword_length(writeburst_dword_length),
    .writeburst_byteenable_0(writeburst_byteenable_0), .writeburst_byteenable_1(writeburst_byteenable_1), .writeburst_data(writeburst_data),
    .dcachetoicache_write_do(dcachetoicache_write_do), .dcachetoicache_write_address(dcachetoicache_write_address),
    .invddata_do(invddata_do), .invddata_done(invddata_done), .wbinvddata_do(wbinvddata_do), .wbinvddata_done(wbinvddata_done),
    .dcache_busy(dcache_busy_c),
    .pre_do(p_pre_do), .pre_index(p_pre_index), .fast_pages(p_fast_pages), .fast_hits(p_fast_hits),
    .mp_ld(p_d_ld), .mp_st(p_d_st), .mp_idx(p_d_idx), .mp_off(mpl_a[3:0]), .mp_ld_hit(p_d_ld_hit), .mp_rdata(p_d_rdata),
    .mp_st_paddr(p_d_st_paddr), .mp_st_len(p_d_st_len), .mp_st_data(p_d_st_data), .mp_st_done(p_d_st_done), .mp_q_good(p_d_qgood)
);
wire _dc_unused = &{ 1'b0, dc_writeline_do, dc_writeline_address, dc_writeline_line, 1'b0 };

// I/O waits for the dcache, queued writes, a posted write and a write still on the bus
// (MEMPIPE: also a store still in the pipe - done for the core at accept, not yet in the write queue: an OUT after it
//  must not reach the device first)
assign dcache_busy = dcache_busy_c || tlb_write_posted || avm_write || mp_busy;

//==============================================================================
// write queue: 4 write bursts, in order, drained by the bus master before any read
//==============================================================================
reg  [97:0] wq [0:3];                       // { address[31:0], dword_length, be0, be1, data[55:0] }
reg  [1:0]  wq_rd, wq_wr;
reg  [2:0]  wq_n;
wire        wq_pop;
assign wq_full  = wq_n == 3'd4;
assign wq_empty = wq_n == 3'd0;
wire        wq_push = writeburst_do && ~wq_full;
wire [97:0] wq_head = wq[wq_rd];
always @(posedge clk) if(wq_push) wq[wq_wr] <= { writeburst_address, writeburst_dword_length, writeburst_byteenable_0, writeburst_byteenable_1, writeburst_data };
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin wq_rd <= 2'd0; wq_wr <= 2'd0; wq_n <= 3'd0; end
    else begin
        if(wq_push) wq_wr <= wq_wr + 2'd1;
        if(wq_pop)  wq_rd <= wq_rd + 2'd1;
        wq_n <= wq_n + { 2'd0, wq_push } - { 2'd0, wq_pop };
    end
end

//==============================================================================
// dcache -> icache invalidations: 32 line addresses; an overflow flushes the whole icache
//==============================================================================
reg  [27:0] iq [0:31];
reg  [4:0]  iq_rd, iq_wr;
reg  [5:0]  iq_n;
reg         iq_overflow;
wire        dcachetoicache_accept_do;
wire        iq_full = iq_n == 6'd32;
wire        iq_empty = iq_n == 6'd0;
wire        iq_pop  = dcachetoicache_accept_do && ~iq_empty;
wire        iq_push = dcachetoicache_write_do && (~iq_full || iq_pop);
wire        icache_flush_done;
wire        icache_flush_do = invdcode_do || iq_overflow;
assign invdcode_done = icache_flush_done && invdcode_do;
always @(posedge clk) if(iq_push) iq[iq_wr] <= dcachetoicache_write_address[31:4];
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin iq_rd <= 5'd0; iq_wr <= 5'd0; iq_n <= 6'd0; iq_overflow <= 1'b0; end
    else begin
        if(iq_push) iq_wr <= iq_wr + 5'd1;
        if(iq_pop)  iq_rd <= iq_rd + 5'd1;
        iq_n <= iq_n + { 5'd0, iq_push } - { 5'd0, iq_pop };
        if(dcachetoicache_write_do && iq_full && ~iq_pop) iq_overflow <= 1'b1;
        else if(icache_flush_done) iq_overflow <= 1'b0;
    end
end

//==============================================================================
// icache
//==============================================================================
wire         readcode_do;
wire [31:0]  readcode_address;
wire         readcode_done, readcode_partial_done;
wire [127:0] readcode_line;
wire [31:0]  readcode_partial;

cpu_icache icache_inst(
    .clk(clk), .rst_n(rst_n), .pr_reset(pr_reset),
    .icacheread_do(icacheread_do), .icacheread_address(icacheread_address), .icacheread_length(pr_fast ? pr_len : pc_length),
    .icacheread_cache_disable(icacheread_cache_disable),
    .readcode_do(readcode_do), .readcode_done(readcode_done), .readcode_address(readcode_address), .readcode_line(readcode_line),
    .readcode_partial(readcode_partial), .readcode_partial_done(readcode_partial_done),
    .dcachetoicache_accept_do(dcachetoicache_accept_do), .dcachetoicache_accept_address({ iq[iq_rd], 4'd0 }),
    .dcachetoicache_accept_empty(iq_empty),
    .prefetchfifo_write_do(prefetchfifo_write_do), .prefetchfifo_write_data(prefetchfifo_write_data),
    .prefetched_do(prefetched_do), .prefetched_length(prefetched_length),
    .invdcode_do(icache_flush_do), .invdcode_done(icache_flush_done)
);

//==============================================================================
// bus master: one transaction at a time; queued writes first, then uncached data reads,
// data line fills, code reads. Read requests are held until their done.
//==============================================================================
reg        rb_held, rl_held, rc_held;
reg [31:0] rb_addr, rl_addr, rc_addr;
reg [1:0]  rb_dwl;
reg [3:0]  rb_bl;
wire       b_rb_do = readburst_do || rb_held;   wire [31:0] b_rb_addr = readburst_do ? readburst_address : rb_addr;
wire [1:0] b_rb_dwl = readburst_do ? readburst_dword_length : rb_dwl;  wire [3:0] b_rb_bl = readburst_do ? readburst_byte_length : rb_bl;
wire       b_rl_do = readline_do || rl_held;    wire [31:0] b_rl_addr = readline_do ? readline_address : rl_addr;
wire       b_rc_do = readcode_do || rc_held;    wire [31:0] b_rc_addr = readcode_do ? readcode_address : rc_addr;
always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin rb_held <= 1'b0; rl_held <= 1'b0; rc_held <= 1'b0; rb_addr <= 32'd0; rl_addr <= 32'd0; rc_addr <= 32'd0; rb_dwl <= 2'd0; rb_bl <= 4'd0; end
    else begin
        if(readburst_do && ~readburst_done) begin rb_held <= 1'b1; rb_addr <= readburst_address; rb_dwl <= readburst_dword_length; rb_bl <= readburst_byte_length; end
        else if(readburst_done) rb_held <= 1'b0;
        if(readline_do && ~readline_done) begin rl_held <= 1'b1; rl_addr <= readline_address; end
        else if(readline_done) rl_held <= 1'b0;
        if(readcode_do && ~readcode_done) begin rc_held <= 1'b1; rc_addr <= readcode_address; end
        else if(readcode_done) rc_held <= 1'b0;
    end
end

localparam [1:0] B_IDLE = 2'd0, B_WRITE = 2'd1, B_READ = 2'd2, B_CODE = 2'd3;
reg  [1:0]  b_state;
reg  [1:0]  b_cnt;
reg  [31:0] bus0, bus1, bus2, bus3, bus_code;
reg  [3:0]  be_next;
reg         rb_trig, rl_trig, rc_trig;
wire [7:0]  rb_be8 = ((8'd1 << b_rb_bl[2:0]) - 8'd1) << b_rb_addr[1:0];
wire [3:0]  rb_be  = (b_rb_bl <= 4'd3 && { 1'b0, b_rb_addr[1:0] } + b_rb_bl[2:0] <= 3'd4) ? rb_be8[3:0] : 4'b1111;

assign wq_pop          = b_state == B_IDLE && ~wq_empty;
assign readburst_done  = b_state == B_IDLE && rb_trig;
assign readline_done   = b_state == B_IDLE && rl_trig;
assign readcode_done   = b_state == B_IDLE && rc_trig;
assign readburst_data  = { bus2, bus1, bus0 };
assign readline_line   = { bus3, bus2, bus1, bus0 };
assign readcode_line   = { bus3, bus2, bus1, bus0 };
assign readcode_partial = bus_code;
assign readcode_partial_done = b_state == B_CODE && avm_readdatavalid && b_cnt != 2'd3;

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        b_state <= B_IDLE; b_cnt <= 2'd0; bus0 <= 32'd0; bus1 <= 32'd0; bus2 <= 32'd0; bus3 <= 32'd0; bus_code <= 32'd0; be_next <= 4'd0;
        rb_trig <= 1'b0; rl_trig <= 1'b0; rc_trig <= 1'b0;
        avm_address <= 32'd0; avm_writedata <= 32'd0; avm_byteenable <= 4'd0; avm_burstcount <= 3'd0; avm_write <= 1'b0; avm_read <= 1'b0;
    end
    else case(b_state)
    B_IDLE: begin
        if(rb_trig) rb_trig <= 1'b0;
        if(rl_trig) rl_trig <= 1'b0;
        if(rc_trig) rc_trig <= 1'b0;
        if(~wq_empty) begin                         // { address, dword_length, be0, be1, data }
            avm_address <= { wq_head[97:68], 2'd0 }; avm_byteenable <= wq_head[63:60]; be_next <= wq_head[59:56];
            avm_burstcount <= { 1'b0, wq_head[65:64] }; avm_write <= 1'b1;
            avm_writedata <= wq_head[31:0]; bus0 <= { 8'd0, wq_head[55:32] };
            b_cnt <= wq_head[65:64] - 2'd1; b_state <= B_WRITE;
        end
        else if(b_rb_do && ~rb_trig) begin
            avm_address <= { b_rb_addr[31:2], 2'd0 }; avm_byteenable <= rb_be; avm_burstcount <= { 1'b0, b_rb_dwl };
            avm_read <= 1'b1; b_cnt <= b_rb_dwl - 2'd1; b_state <= B_READ;
        end
        else if(b_rl_do && ~rl_trig) begin
            avm_address <= { b_rl_addr[31:4], 4'd0 }; avm_byteenable <= 4'hF; avm_burstcount <= 3'd4;
            avm_read <= 1'b1; b_cnt <= 2'd3; b_state <= B_READ;
        end
        else if(b_rc_do && ~rc_trig) begin
            avm_address <= { b_rc_addr[31:2], 2'd0 }; avm_byteenable <= 4'hF; avm_burstcount <= 3'd4;
            avm_read <= 1'b1; b_cnt <= 2'd3; b_state <= B_CODE;
        end
    end
    B_WRITE: if(~avm_waitrequest) begin
        if(b_cnt == 2'd0) begin avm_write <= 1'b0; b_state <= B_IDLE; end
        else begin avm_writedata <= bus0; bus0 <= bus1; bus1 <= bus2; avm_byteenable <= be_next; b_cnt <= b_cnt - 2'd1; end
    end
    B_READ: begin
        if(avm_readdatavalid) begin
            case(avm_burstcount - { 1'b0, b_cnt })
            3'd1: bus0 <= avm_readdata;
            3'd2: bus1 <= avm_readdata;
            3'd3: bus2 <= avm_readdata;
            default: bus3 <= avm_readdata;
            endcase
            b_cnt <= b_cnt - 2'd1;
            if(b_cnt == 2'd0) begin
                if(avm_burstcount == 3'd4) rl_trig <= 1'b1; else rb_trig <= 1'b1;
                b_state <= B_IDLE;
            end
        end
        if(~avm_waitrequest) avm_read <= 1'b0;
    end
    default: begin                                  // B_CODE
        if(avm_readdatavalid) begin
            bus_code <= avm_readdata;
            case(b_cnt)
            2'd3: bus0 <= avm_readdata;
            2'd2: bus1 <= avm_readdata;
            2'd1: bus2 <= avm_readdata;
            default: bus3 <= avm_readdata;
            endcase
            b_cnt <= b_cnt - 2'd1;
            if(b_cnt == 2'd0) begin rc_trig <= 1'b1; b_state <= B_IDLE; end
        end
        if(~avm_waitrequest) avm_read <= 1'b0;
    end
    endcase
end

// synthesis translate_off
always @(posedge clk) if($test$plusargs("memrd"))
    $display("[memrd] %0t rs %0d do %b done %b (r %b now %b) tdo %b tdone %b len %0d len2 %0d addr %h", $time, rs_state, e_read_do, e_read_done, read_done_r, rd_now, tlbread_do, tlbread_done, e_read_length, rs_len2, e_read_address);
// synthesis translate_on
endmodule
