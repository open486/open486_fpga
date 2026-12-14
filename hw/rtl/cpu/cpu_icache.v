// cpu_icache: our L1 instruction cache - a drop-in for ao486's `icache` (same ports,
// docs/MEMORY_UNIT_SPEC.md 2.9, 3.3, 5.6, 5.7), selected with `define OWN_ICACHE (memory.v).
//
// 16 KB, 4-way, 256 sets of 16-byte lines; tag + line per way in block RAM (read in the
// request cycle, used in the next); valid bits + tree PLRU per set in LUT RAM.
// IDLE priority: flush (INVD / invalidation overflow), a pending dcache write to invalidate,
// a fetch. A hit pushes one prefetch FIFO entry (up to 8 + 8 bytes from the fetch address);
// a miss reads the line (or, uncached, 4 dwords from the dword-aligned address) and pushes
// each arriving dword's useful bytes as it comes. A fill is installed even if a prefetch
// reset came meanwhile (as ao486's running code does).
// Difference from ao486's icache: an invalidation that matches no way changes nothing (B13).
module cpu_icache(
    input           clk,
    input           rst_n,
    input           pr_reset,
    input           icacheread_do,
    input   [31:0]  icacheread_address,
    input   [4:0]   icacheread_length,
    input           icacheread_cache_disable,
    output reg          readcode_do,
    input               readcode_done,
    output reg  [31:0]  readcode_address,
    input       [127:0] readcode_line,
    input       [31:0]  readcode_partial,
    input               readcode_partial_done,
    output reg          dcachetoicache_accept_do,
    input [31:0]        dcachetoicache_accept_address,
    input               dcachetoicache_accept_empty,
    output reg          prefetchfifo_write_do,
    output reg [135:0]  prefetchfifo_write_data,
    output reg          prefetched_do,
    output reg [4:0]    prefetched_length,
    input               invdcode_do,
    output reg          invdcode_done
);

localparam [2:0] S_INIT = 3'd0, S_IDLE = 3'd1, S_INV = 3'd2, S_CHECK = 3'd3, S_READ = 3'd4, S_FLUSH = 3'd5;
reg [2:0]  state;
reg [7:0]  clr;
reg [31:0] addr;
reg [4:0]  length;
reg        cd;
reg [11:0] partial;                 // bytes of each arriving dword at / after the fetch address, 3 bits each
reg        reset_waiting;
wire [7:0] idx = addr[11:4];

//------------------------------------------------------------------------------ RAMs
wire        start_inv   = state == S_IDLE && ~invdcode_do && ~dcachetoicache_accept_empty;
// (a fetch may start in a prefetch reset's cycle: cpu_memory then gives the new stream's address - the icache was idle,
// so nothing of the old stream is in flight)
// A reset also aborts a CHECK of the old stream (its line was going to be dropped; a miss there would start a
// memory read nobody wants) and the new stream's fetch starts from it
wire        abort_chk   = state == S_CHECK && pr_reset;
wire        start_fetch = (state == S_IDLE || abort_chk) && ~invdcode_do && dcachetoicache_accept_empty && icacheread_do && icacheread_length != 5'd0;
wire [7:0]  ram_raddr = ~dcachetoicache_accept_empty ? dcachetoicache_accept_address[11:4] : icacheread_address[11:4];
reg  [147:0] ram0 [0:255];
reg  [147:0] ram1 [0:255];
reg  [147:0] ram2 [0:255];
reg  [147:0] ram3 [0:255];
reg  [147:0] q0, q1, q2, q3;
reg  [3:0]   ram_we;
always @(posedge clk) begin
    if(state == S_IDLE || abort_chk) begin q0 <= ram0[ram_raddr]; q1 <= ram1[ram_raddr]; q2 <= ram2[ram_raddr]; q3 <= ram3[ram_raddr]; end
    if(ram_we[0]) ram0[idx] <= { addr[31:12], readcode_line };
    if(ram_we[1]) ram1[idx] <= { addr[31:12], readcode_line };
    if(ram_we[2]) ram2[idx] <= { addr[31:12], readcode_line };
    if(ram_we[3]) ram3[idx] <= { addr[31:12], readcode_line };
end

reg  [6:0] ctl [0:255];                     // { plru[2:0], v3 v2 v1 v0 }
wire [7:0] ctl_widx = (state == S_INIT || state == S_FLUSH) ? clr : idx;
reg        ctl_we;
reg  [6:0] ctl_wdata;
always @(posedge clk) if(ctl_we) ctl[ctl_widx] <= ctl_wdata;
wire [6:0] c = ctl[idx];

wire t0 = q0[147:128] == addr[31:12], t1 = q1[147:128] == addr[31:12], t2 = q2[147:128] == addr[31:12], t3 = q3[147:128] == addr[31:12];
wire h0 = c[0] && t0, h1 = c[1] && t1, h2 = c[2] && t2, h3 = c[3] && t3;
wire hit = h0 || h1 || h2 || h3;
wire [127:0] hline = h0 ? q0[127:0] : h1 ? q1[127:0] : h2 ? q2[127:0] : q3[127:0];
wire [1:0]   hway  = h0 ? 2'd0 : h1 ? 2'd1 : h2 ? 2'd2 : 2'd3;
wire [1:0] victim = ~c[0] ? 2'd0 : ~c[1] ? 2'd1 : ~c[2] ? 2'd2 : ~c[3] ? 2'd3 : (c[6] ? { 1'b1, c[5] } : { 1'b0, c[4] });
function [2:0] plru_touch(input [2:0] p, input [1:0] w);
    plru_touch = w[1] ? { 1'b0, ~w[0], p[0] } : { 1'b1, p[1], ~w[0] };
endfunction

//------------------------------------------------------------------------------ prefetch FIFO entries
wire [3:0]   off   = addr[3:0];
wire [4:0]   room  = 5'd16 - { 1'b0, off };
wire [4:0]   lo_n  = (room > 5'd8 ? 5'd8 : room) > length ? length : (room > 5'd8 ? 5'd8 : room);
wire [4:0]   hi_n  = (off < 4'd8 && length > 5'd8) ? (length - 5'd8 > { 1'b0, 4'd8 - off } ? { 1'b0, 4'd8 - off } : length - 5'd8) : 5'd0;
wire [127:0] sh_lo = hline >> { off, 3'b000 };
wire [127:0] sh_hi = hline >> { off, 3'b000 } >> 64;
wire [135:0] entry_line = { hi_n[3:0], sh_hi[63:0], lo_n[3:0], sh_lo[63:0] };

wire [2:0]   pl_cur  = partial[2:0];
wire [4:0]   pl_take = ({ 2'b00, pl_cur } > length) ? length : { 2'b00, pl_cur };
wire [31:0]  pdata   = readcode_partial >> { 3'd4 - pl_cur, 3'b000 };
wire [3:0]   p_n     = (pl_cur == 3'd1) ? 4'd1 : pl_take[3:0];
wire [135:0] entry_partial = { 4'd0, 64'd0, p_n, 32'd0, pdata };

// bytes per dword at / after the fetch address: line fill (from addr[3:0]) or uncached burst (addr[1:0])
function [2:0] dw_bytes(input [4:0] start, input [1:0] i);   // bytes of dword i at or after byte 'start'
    reg [4:0] lo, hi, d;
    begin lo = { 1'b0, i, 2'b00 }; hi = lo + 5'd4; d = hi - start;
          dw_bytes = (start >= hi) ? 3'd0 : (start <= lo) ? 3'd4 : d[2:0]; end
endfunction
wire [4:0]  in_off = { 1'b0, icacheread_address[3:0] };
wire [11:0] parts_line  = { dw_bytes(in_off, 2'd3), dw_bytes(in_off, 2'd2), dw_bytes(in_off, 2'd1), dw_bytes(in_off, 2'd0) };
wire [11:0] parts_burst = { 3'd4, 3'd4, 3'd4, 3'd4 - { 1'b0, icacheread_address[1:0] } };

//------------------------------------------------------------------------------ state machine
wire live = ~pr_reset && ~reset_waiting;
always @(*) begin
    readcode_do = 1'b0; readcode_address = 32'd0; dcachetoicache_accept_do = 1'b0;
    prefetchfifo_write_do = 1'b0; prefetchfifo_write_data = 136'd0; prefetched_do = 1'b0; prefetched_length = 5'd0;
    invdcode_done = 1'b0; ram_we = 4'd0; ctl_we = 1'b0; ctl_wdata = 7'd0;
    case(state)
    S_INIT:  begin ctl_we = 1'b1; ctl_wdata = 7'd0; end
    S_FLUSH: begin ctl_we = 1'b1; ctl_wdata = 7'd0; invdcode_done = clr == 8'd255; end
    S_IDLE:  if(start_inv) dcachetoicache_accept_do = 1'b1;
    S_INV: begin                                    // drop the matching way only (B13)
        if(h0 || h1 || h2 || h3) begin ctl_we = 1'b1; ctl_wdata = { c[6:4], c[3:0] & ~{ h3, h2, h1, h0 } }; end
    end
    S_CHECK: begin
        if(hit) begin
            if(live) begin
                prefetchfifo_write_do = 1'b1; prefetchfifo_write_data = entry_line;
                prefetched_do = 1'b1;
                ctl_we = 1'b1; ctl_wdata = { plru_touch(c[6:4], hway), c[3:0] };
            end
        end
        else if(~pr_reset) begin
            readcode_do = 1'b1;
            readcode_address = cd ? { addr[31:2], 2'd0 } : { addr[31:4], 4'd0 };
        end
    end
    S_READ: begin
        if(live && (readcode_partial_done || readcode_done) && pl_cur != 3'd0 && length != 5'd0) begin
            prefetchfifo_write_do = 1'b1; prefetchfifo_write_data = entry_partial;
            prefetched_do = 1'b1;
        end
        if(readcode_done && ~cd) begin              // install the line (even after a prefetch reset)
            ram_we = 4'd1 << victim;
            ctl_we = 1'b1; ctl_wdata = { plru_touch(c[6:4], victim), c[3:0] | (4'd1 << victim) };
        end
    end
    default: ;
    endcase
    // (T59) the length from the state alone (used only with prefetched_do): gated by the bus's readdatavalid it was in
    // front of cpu_memory's pf_linear / pf_limit adders (-0.48 ns at 58.8 MHz)
    prefetched_length = (state == S_CHECK) ? room : pl_take;
end

always @(posedge clk or negedge rst_n) begin
    if(rst_n == 1'b0) begin
        state <= S_INIT; clr <= 8'd0; addr <= 32'd0; length <= 5'd0; cd <= 1'b0; partial <= 12'd0; reset_waiting <= 1'b0;
    end
    else begin
        if(pr_reset && state == S_READ) reset_waiting <= 1'b1; else if(state == S_IDLE || abort_chk) reset_waiting <= 1'b0;
        case(state)
        S_INIT:  begin clr <= clr + 8'd1; if(clr == 8'd255) state <= S_IDLE; end
        S_FLUSH: begin clr <= clr + 8'd1; if(clr == 8'd255) state <= S_IDLE; end
        S_IDLE: begin
            length <= icacheread_length; cd <= icacheread_cache_disable;
            if(invdcode_do) begin state <= S_FLUSH; clr <= 8'd0; end
            else if(start_inv) begin state <= S_INV; addr <= dcachetoicache_accept_address; end
            else if(start_fetch) begin
                state <= S_CHECK; addr <= icacheread_address;
                partial <= icacheread_cache_disable ? parts_burst : parts_line;
            end
        end
        S_INV:   state <= S_IDLE;
        S_CHECK: if(abort_chk) begin
                     if(start_fetch) begin addr <= icacheread_address; length <= icacheread_length; cd <= icacheread_cache_disable;
                                           partial <= icacheread_cache_disable ? parts_burst : parts_line; end
                     else state <= S_IDLE;
                 end
                 else state <= hit ? S_IDLE : S_READ;
        S_READ: begin
            if(live && (readcode_partial_done || readcode_done)) begin
                if(pl_cur != 3'd0 && length != 5'd0) length <= length - pl_take;
                partial <= { 3'd0, partial[11:3] };
            end
            if(readcode_done) state <= S_IDLE;
        end
        default: state <= S_IDLE;
        endcase
    end
end

endmodule
