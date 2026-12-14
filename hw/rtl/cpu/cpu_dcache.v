// cpu_dcache: our L1 data cache - a drop-in for ao486's `dcache` (same ports, see
// docs/MEMORY_UNIT_SPEC.md section 5), selected with `define OWN_DCACHE (memory.v).
//
// 16 KB, 4-way set associative, 256 sets of 16-byte lines (index addr[11:4], tag
// addr[31:12]); tag + line per way in block RAM, read in the request cycle and used in the
// next; valid bits + tree PLRU per set in LUT RAM.
//
// Policy (differences from ao486's dcache):
//  - write-through, NO write-allocate: a write miss only goes to the write buffer (B3);
//  - no dirty lines: memory is always up to date, so nothing is ever written back - no
//    writeline traffic, and WBINVD is the same as INVD (B4);
//  - "cache disable" stops allocation only (resident lines are still used, as on a 486).
// Read data formatting is ao486's (bytes above the requested length are not masked: the
// line continues, zero past its end; uncached reads return the burst register bytes).
module cpu_dcache(
    input               clk,
    input               rst_n,
    input               dcacheread_do,
    output reg          dcacheread_done,
    input   [3:0]       dcacheread_length,
    input               dcacheread_cache_disable,
    input   [31:0]      dcacheread_address,
    output reg [63:0]   dcacheread_data,
    input               dcachewrite_do,
    output reg          dcachewrite_done,
    input   [2:0]       dcachewrite_length,
    input               dcachewrite_cache_disable,
    input   [31:0]      dcachewrite_address,
    input               dcachewrite_write_through,
    input   [31:0]      dcachewrite_data,
    output reg          readline_do,
    input               readline_done,
    output  [31:0]      readline_address,
    input   [127:0]     readline_line,
    output reg          readburst_do,
    input               readburst_done,
    output  [31:0]      readburst_address,
    output  [1:0]       readburst_dword_length,
    output  [3:0]       readburst_byte_length,
    input   [95:0]      readburst_data,
    output              writeline_do,
    input               writeline_done,
    output      [31:0]  writeline_address,
    output      [127:0] writeline_line,
    output reg          writeburst_do,
    input               writeburst_done,
    input               writeburst_full,
    input               writeburst_empty,
    output      [31:0]  writeburst_address,
    output      [1:0]   writeburst_dword_length,
    output      [3:0]   writeburst_byteenable_0,
    output      [3:0]   writeburst_byteenable_1,
    output      [55:0]  writeburst_data,
    output reg          dcachetoicache_write_do,
    output      [31:0]  dcachetoicache_write_address,
    input               invddata_do,
    output reg          invddata_done,
    input               wbinvddata_do,
    output reg          wbinvddata_done,
    output              dcache_busy,
    input               pre_do,             // (the memory pipe) pre-read this set
    input       [7:0]   pre_index,
    input       [79:0]  fast_pages,         // the TLB set's 4 physical pages (or the linear page, paging off)
    input       [3:0]   fast_hits,          // which of them hit
    // (MEMPIPE, docs/MEMPIPE.md) the memory pipe's request in its check cycle (S): its set was pre-read (pre_*)
    // when it was accepted. A load is answered from the pre-read set on a hit (mp_ld_hit, mp_rdata); a store
    // is merged into its line on a hit (the RAM's write port) and goes to the write queue either way
    // (mp_st_done; not while the queue is full). Only in IDLE, with no request on the old ports.
    input               mp_ld,
    input               mp_st,
    input       [7:0]   mp_idx,
    input       [3:0]   mp_off,             // the request's own byte offset (the pre-read's offset may be another's)
    output              mp_ld_hit,
    output      [63:0]  mp_rdata,
    input       [31:0]  mp_st_paddr,
    input       [2:0]   mp_st_len,
    input       [31:0]  mp_st_data,
    output              mp_st_done,
    output              mp_q_good           // the pre-read set is mp_idx's and unwritten since
);

localparam [2:0] S_INIT = 3'd0, S_IDLE = 3'd1, S_RCHECK = 3'd2, S_RFILL = 3'd3, S_RBURST = 3'd4,
                 S_WCHECK = 3'd5, S_INV = 3'd6;
reg [2:0]  state;
reg [7:0]  clr;                     // INIT / INV counter
reg        inv_wb;                  // the running INV is for WBINVD

// the latched request
reg [31:0] addr;
reg [3:0]  len;
reg        cd;
reg [31:0] wdata;
wire [7:0] idx = addr[11:4];

//------------------------------------------------------------------------------ RAMs
// tag + line per way (148 bits), read address from the request in IDLE
wire        start_rd = state == S_IDLE && ~invddata_do && ~wbinvddata_do && ~dcachewrite_do && dcacheread_do;
// (M2) a slow read check whose RAM output holds another set (the read cycle pre-read the next request's set): read
// its own set first (one more cycle, only on the slow path)
wire        rr_need  = state == S_RCHECK && q_idx != idx;
wire        start_wr = state == S_IDLE && ~invddata_do && ~wbinvddata_do && dcachewrite_do;
// (M1: in a write's check cycle the request still shows the write - held - but the read port pre-reads the next read)
// (a write waiting in its check cycle for the write queue keeps its set in q: a pre-read only in the cycle it completes -
//  MEMPIPE pre-reads every cycle, and a split write's second half once merged into another set's line, 3 Dec 2026)
wire        wc_go     = state == S_WCHECK && ~writeburst_full;
wire [7:0]  ram_raddr = rr_need ? idx : state == S_WCHECK ? pre_index :
                        dcachewrite_do ? dcachewrite_address[11:4] : dcacheread_do ? dcacheread_address[11:4] : pre_index;
// (M1) also a pre-read during a write's check cycle (the write uses the other RAM port)
wire        ram_rd    = (state == S_IDLE && (dcachewrite_do || dcacheread_do || pre_do)) || (wc_go && pre_do) || rr_need;
reg  [7:0]  q_idx;
reg         q_ok;                          // q holds set q_idx and no RAM write happened since
reg  [147:0] ram0 [0:255];
reg  [147:0] ram1 [0:255];
reg  [147:0] ram2 [0:255];
reg  [147:0] ram3 [0:255];
reg  [147:0] q0, q1, q2, q3;
reg  [3:0]   ram_we;
reg  [147:0] ram_wdata;
wire [7:0]  widx = mp_st_go ? mp_idx : idx;   // (MEMPIPE: the pipe's store writes its own set)
always @(posedge clk) begin
    if(ram_rd) begin q0 <= ram0[ram_raddr]; q1 <= ram1[ram_raddr]; q2 <= ram2[ram_raddr]; q3 <= ram3[ram_raddr]; end
    if(ram_we[0]) ram0[widx] <= ram_wdata;
    if(ram_we[1]) ram1[widx] <= ram_wdata;
    if(ram_we[2]) ram2[widx] <= ram_wdata;
    if(ram_we[3]) ram3[widx] <= ram_wdata;
end

// control per set: { plru[2:0], v3, v2, v1, v0 }
reg  [6:0] ctl [0:255];
wire [7:0] ctl_widx = (state == S_INIT || state == S_INV) ? clr : (state == S_IDLE) ? q_idx : idx;
reg        ctl_we;
reg  [6:0] ctl_wdata;
always @(posedge clk) if(ctl_we) ctl[ctl_widx] <= ctl_wdata;
wire [6:0] c = ctl[idx];
wire [6:0] cf = ctl[q_idx];                // the pre-read set (fast path)

wire h0 = c[0] && q0[147:128] == addr[31:12];
wire h1 = c[1] && q1[147:128] == addr[31:12];
wire h2 = c[2] && q2[147:128] == addr[31:12];
wire h3 = c[3] && q3[147:128] == addr[31:12];
// fast path: each way's tag against each of the TLB's 4 candidate pages, in parallel
function m4(input [19:0] t, input [79:0] p, input [3:0] h);
    m4 = (h[0] && t == p[19:0]) || (h[1] && t == p[39:20]) || (h[2] && t == p[59:40]) || (h[3] && t == p[79:60]);
endfunction
wire f0 = cf[0] && m4(q0[147:128], fast_pages, fast_hits);
wire f1 = cf[1] && m4(q1[147:128], fast_pages, fast_hits);
wire f2 = cf[2] && m4(q2[147:128], fast_pages, fast_hits);
wire f3 = cf[3] && m4(q3[147:128], fast_pages, fast_hits);
wire [127:0] fline = f0 ? q0[127:0] : f1 ? q1[127:0] : f2 ? q2[127:0] : q3[127:0];
wire [1:0]   fway  = f0 ? 2'd0 : f1 ? 2'd1 : f2 ? 2'd2 : 2'd3;
wire [127:0] fshift = fline >> { mp_off, 3'b000 };
// (MEMPIPE) the pipe's request: the pre-read set must be its own (q_idx) and unwritten since (q_ok)
wire         mp_free  = state == S_IDLE && ~dcacheread_do && ~dcachewrite_do && ~invddata_do && ~wbinvddata_do;
wire         mp_qgood = q_ok && q_idx == mp_idx;
wire         fany     = f0 || f1 || f2 || f3;
assign       mp_ld_hit = mp_ld && mp_free && mp_qgood && fany;
assign       mp_q_good = mp_qgood;
assign       mp_rdata  = fshift[63:0];
wire         mp_st_go  = mp_st && mp_free && mp_qgood && ~writeburst_full;
assign       mp_st_done = mp_st_go;
wire [19:0]  ftag = f0 ? q0[147:128] : f1 ? q1[147:128] : f2 ? q2[147:128] : q3[147:128];
wire hit = (h0 || h1 || h2 || h3) && ~rr_need;
wire [127:0] hline = h0 ? q0[127:0] : h1 ? q1[127:0] : h2 ? q2[127:0] : q3[127:0];
wire [1:0]   hway  = h0 ? 2'd0 : h1 ? 2'd1 : h2 ? 2'd2 : 2'd3;

// tree PLRU: bit 6 picks 0/1 (0) vs 2/3 (1) as the victim half; bit 4 within 0/1, bit 5 within 2/3
wire [1:0] victim = ~c[0] ? 2'd0 : ~c[1] ? 2'd1 : ~c[2] ? 2'd2 : ~c[3] ? 2'd3 :
                    (c[6] ? { 1'b1, c[5] } : { 1'b0, c[4] });
function [2:0] plru_touch(input [2:0] p, input [1:0] w);   // point away from way w
    plru_touch = w[1] ? { 1'b0, ~w[0], p[0] } : { 1'b1, p[1], ~w[0] };
endfunction
// (p = { bit6, bit5, bit4 })

//------------------------------------------------------------------------------ data formatting
wire [127:0] fill_shift = readline_line >> { addr[3:0], 3'b000 };
wire [127:0] hit_shift  = hline >> { addr[3:0], 3'b000 };
wire [95:0]  burst_shift = readburst_data >> { addr[1:0], 3'b000 };
wire [3:0]   dw_end     = { 2'b00, addr[1:0] } + len - 4'd1;
assign readburst_address      = addr;
assign readburst_dword_length = dw_end[3:2] + 2'd1;
assign readburst_byte_length  = len;
assign readline_address       = { addr[31:4], 4'd0 };

// (MEMPIPE: a store from the pipe drives the write queue and the icache invalidation in its check cycle)
wire         mps_now = mp_st_go;
wire [31:0]  w_a     = mps_now ? mp_st_paddr : addr;
wire [2:0]   w_l     = mps_now ? mp_st_len : len[2:0];
wire [31:0]  w_d     = mps_now ? mp_st_data : wdata;
wire [7:0]   be8w    = ((8'd1 << w_l) - 8'd1) << w_a[1:0];
assign writeburst_address      = w_a;
assign writeburst_dword_length = ({ 2'b00, w_a[1:0] } + { 1'b0, w_l } - 4'd1) >> 2 == 4'd0 ? 2'd1 : 2'd2;
assign writeburst_byteenable_0 = be8w[3:0];
assign writeburst_byteenable_1 = be8w[7:4];
assign writeburst_data         = { 24'd0, w_d } << { w_a[1:0], 3'b000 };
assign dcachetoicache_write_address = w_a;

wire [127:0] wmask  = ({ 96'd0, ((32'd1 << { w_l, 3'b000 }) - 32'd1) | (w_l == 3'd4 ? 32'hFFFFFFFF : 32'd0) }) << { w_a[3:0], 3'b000 };
wire [127:0] wshift = { 96'd0, w_d } << { w_a[3:0], 3'b000 };
wire [127:0] merged = (hline & ~wmask) | (wshift & wmask);
wire [127:0] fmerged = (fline & ~wmask) | (wshift & wmask);      // (the pipe's store: into the pre-read line)

assign writeline_do      = 1'b0;     // never: no dirty lines
assign writeline_address = 32'd0;
assign writeline_line    = 128'd0;
assign dcache_busy       = state != S_IDLE || ~writeburst_empty;

//------------------------------------------------------------------------------ state machine
always @(*) begin
    dcacheread_done = 1'b0; dcacheread_data = 64'd0;
    dcachewrite_done = 1'b0; writeburst_do = 1'b0; dcachetoicache_write_do = 1'b0;
    ram_we = 4'd0; ram_wdata = 148'd0; ctl_we = 1'b0; ctl_wdata = 7'd0;
    invddata_done = 1'b0; wbinvddata_done = 1'b0;
    case(state)
    S_INIT: begin ctl_we = 1'b1; ctl_wdata = 7'd0; end
    S_INV: begin
        ctl_we = 1'b1; ctl_wdata = 7'd0;
        if(clr == 8'd255) begin invddata_done = ~inv_wb; wbinvddata_done = inv_wb; end
    end
    S_IDLE: if(mp_ld_hit) begin                        // (MEMPIPE) a load hit: only the PLRU
        ctl_we = 1'b1; ctl_wdata = { plru_touch(cf[6:4], fway), cf[3:0] };
    end
    else if(mp_st_go) begin                         // (MEMPIPE) a store: the write queue, the icache, the line on a hit
        writeburst_do = 1'b1; dcachetoicache_write_do = 1'b1;
        if(fany) begin
            ram_we = 4'd1 << fway; ram_wdata = { ftag, fmerged };
            ctl_we = 1'b1; ctl_wdata = { plru_touch(cf[6:4], fway), cf[3:0] };
        end
    end
    S_RCHECK: if(hit) begin
        dcacheread_done = 1'b1; dcacheread_data = hit_shift[63:0];
        ctl_we = 1'b1; ctl_wdata = { plru_touch(c[6:4], hway), c[3:0] };
    end
    S_RFILL: if(readline_done) begin
        dcacheread_done = 1'b1; dcacheread_data = fill_shift[63:0];
        ram_we = 4'd1 << victim; ram_wdata = { addr[31:12], readline_line };
        ctl_we = 1'b1; ctl_wdata = { plru_touch(c[6:4], victim), c[3:0] | (4'd1 << victim) };
    end
    S_RBURST: if(readburst_done) begin dcacheread_done = 1'b1; dcacheread_data = burst_shift[63:0]; end
    S_WCHECK: if(~writeburst_full) begin
        writeburst_do = 1'b1; dcachewrite_done = 1'b1; dcachetoicache_write_do = 1'b1;
        if(hit) begin
            ram_we = 4'd1 << hway; ram_wdata = { addr[31:12], merged };
            ctl_we = 1'b1; ctl_wdata = { plru_touch(c[6:4], hway), c[3:0] };
        end
    end
    default: ;
    endcase
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        state <= S_INIT; clr <= 8'd0; inv_wb <= 1'b0; addr <= 32'd0; len <= 4'd0; cd <= 1'b0; wdata <= 32'd0;
        readline_do <= 1'b0; readburst_do <= 1'b0; q_idx <= 8'd0; q_ok <= 1'b0;
    end
    else begin
        readline_do <= 1'b0; readburst_do <= 1'b0;
        // q stays good unless a RAM write hits its set (a read of the set being written gives the old line)
        if(ram_rd) begin q_idx <= ram_raddr; q_ok <= ~(|ram_we && ram_raddr == widx); end
        else if(|ram_we && q_idx == widx) q_ok <= 1'b0;
        case(state)
        S_INIT: begin clr <= clr + 8'd1; if(clr == 8'd255) state <= S_IDLE; end
        S_INV:  begin clr <= clr + 8'd1; if(clr == 8'd255) state <= S_IDLE; end
        S_IDLE: begin
            if(invddata_do || wbinvddata_do) begin state <= S_INV; clr <= 8'd0; inv_wb <= ~invddata_do; end
            else if(start_wr) begin
                state <= S_WCHECK; addr <= dcachewrite_address; len <= { 1'b0, dcachewrite_length };
                cd <= dcachewrite_cache_disable; wdata <= dcachewrite_data;
            end
            else if(start_rd) begin
                state <= S_RCHECK; addr <= dcacheread_address; len <= dcacheread_length; cd <= dcacheread_cache_disable;
            end
        end
        S_RCHECK: begin
            if(rr_need) ;                                   // (its own set arrives next cycle)
            else if(hit) state <= S_IDLE;
            else if(cd) begin state <= S_RBURST; readburst_do <= 1'b1; end
            else        begin state <= S_RFILL;  readline_do  <= 1'b1; end
        end
        S_RFILL:  if(readline_done)  state <= S_IDLE;
        S_RBURST: if(readburst_done) state <= S_IDLE;
        S_WCHECK: if(~writeburst_full) state <= S_IDLE;
        default: state <= S_IDLE;
        endcase
    end
end

// synthesis translate_off
wire _unused_ok = &{ 1'b0, dcachewrite_write_through, writeline_done, writeburst_done, 1'b0 };
// synthesis translate_on

// synthesis translate_off
integer quiet_d = 0;
always @(posedge clk) begin
    quiet_d <= (dcacheread_done || dcachewrite_done || state != S_IDLE) ? 0 : quiet_d + 1;
    if(quiet_d == 200000) $display("[dc] QUIET: state %0d rdo %b pre_do %b wdo %b inv %b/%b | q_idx %h q_ok %b", state, dcacheread_do, pre_do, dcachewrite_do, invddata_do, wbinvddata_do, q_idx, q_ok);
end
always @(posedge clk) if($test$plusargs("dctrace") && (|ram_we || writeburst_do)) $display("[dc] %0t st %0d we %b widx %h | addr %h len %0d wdata %h | mp_st_go %b mp_idx %h paddr %h | wb %b w_a %h w_d %h",
    $time, state, ram_we, widx, addr, len, wdata, mp_st_go, mp_idx, mp_st_paddr, writeburst_do, w_a, w_d);
// synthesis translate_on
endmodule
