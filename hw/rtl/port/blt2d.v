// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// blt2d: 2D accelerator for the SVGA linear framebuffer (docs/ACCEL_2D.md): solid fill, screen-to-screen copy,
// mono -> colour expansion (text).
//
// Registers: memory mapped at E0FFF000h (the mm_* port, from pc_soc's decode in front of mem_map - what the Windows
// driver uses: Windows traps / blocks ring-3 and DOS-box I/O to 2A0h) and as I/O ports (DOS tools), same layout:
//   2A0h  read: ID / STATUS { 16'h2D42 "B-", 8'h01 version, 7'd0, busy }   write: CMD (starts an operation)
//   2A4h  DST     byte offset of the destination's first pixel in the framebuffer
//   2A8h  SRC     byte offset of the source's first pixel (copy)
//   2ACh  PITCH   [15:0] destination pitch in bytes, [31:16] source pitch (copy)
//   2B0h  SIZE    [15:0] width in pixels, [31:16] height in rows
//   2B4h  COLOR   fill colour (8 bpp: [7:0], 16 bpp: [15:0])
//   2B8h  BG      background (mono expansion, opaque)
//   2BCh  (read: aux)
// CMD: [1:0] operation (1 solid fill, 2 copy, 3 mono expand), [2] 16 bpp (else 8), [3] expand: opaque (0 bits are
// drawn in BG; else transparent: only the 1 bits, in COLOR). A CMD write while busy is ignored.
// Mono expand (EXPAND = 1): the source is a 2 KB block-RAM bit buffer, written by the CPU through the mb_* port
// (pc_soc: E0FFF800h-E0FFFFFFh, byte enables honoured) while the blitter is idle. Bit order as in Windows' mono
// bitmaps: byte n of the buffer is (dword n/4, bits 8*(n%4)+7..+0), its bit 7 the leftmost pixel. SRC[13:0] is the
// bit address of the rectangle's top-left pixel (byte * 8 + 7 - bit), PITCH[31:16] the source's row pitch in bytes.
// Per destination dword the engine takes the next 4 (8 bpp) / 2 (16 bpp) bits from a 64-bit window of two buffer
// dwords (a third prefetched); transparent dwords with no 1 bits are skipped (no bus beat).
// Paged source (PAGED = 1, version 6; CMD bit 4 with a copy): the source is system RAM, not the framebuffer - SRC
// is an offset in a virtual space of 4 KB pages whose physical addresses are in the bit buffer (entry n = the
// physical address of page n, bits 31:12; up to 512 pages = 2 MB), written by the CPU like a mono bitmap. Each
// 16-byte source burst takes its page from there (bursts are 16-byte aligned: none crosses a page). Forward only
// (the source never overlaps the screen). For memory bitmap -> screen BitBlts (docs/ACCEL_2D.md).
// DST / SRC are the rectangles' top-left pixels. Copy is overlap-safe: with the destination above the source
// (DST > SRC) the blitter works backwards - rows bottom-up, chunks right to left - like memmove.
// Copy, per row: chunks of up to 256 bytes; each chunk's source is read as 16-byte line bursts (burstcount 4) into
// a 128-dword buffer, then written to the destination a dword per beat (byte-shifted when the alignments differ).
//
// Memory: an Avalon master (CPU-physical addresses, E0000000h + offset: mem_map maps them to the framebuffer in
// DDR3), granted by avm_dma_arb. Fill: one dword write per beat, byte enables for a row's partial first / last
// dword; the bridge's write combining merges the stream.
module blt2d #(
    parameter [15:0] PORT = 16'h02A0,
    parameter [31:0] FB   = 32'hE0000000,
    parameter        COPY = 0,                  // 1: the copy engine (operation 2); 0: fill only (smaller)
    parameter        CURSOR = 0,                // 1: the SoC has the hardware cursor (reported in the version only)
    parameter        EXPAND = 0,                // 1: mono -> colour expansion (operation 3; version 5)
    parameter        PAGED  = 0                 // 1: paged system-RAM source for copies (CMD bit 4; version 6; needs EXPAND)
)(
    input               clk,
    input               rst_n,

    input       [15:0]  io_address,             // dword aligned
    input       [3:0]   io_byteenable,          // byte / word accesses update only their bytes (Windows' I/O
                                                // emulation may split a 32-bit OUT)
    input               io_read,
    input               io_write,               // committed when io_wack (the bus accepted it)
    input               io_wack,
    input       [31:0]  io_writedata,
    output reg  [31:0]  io_readdata,
    output              sel,

    input               mm_write,               // memory-mapped register access (one dword; byte enables)
    input       [2:0]   mm_ra,
    input       [3:0]   mm_be,
    input       [31:0]  mm_wdata,
    output      [31:0]  mm_rdata,
    input       [31:0]  aux,                    // register 7 (read only): board diagnostics (the last reset's cause)
    input               mb_write,               // mono buffer write (one dword, byte enables), registered here
    input       [8:0]   mb_a,
    input       [3:0]   mb_be,
    input       [31:0]  mb_wdata,

    output reg  [31:0]  m_address,
    output reg  [3:0]   m_byteenable,
    output      [2:0]   m_burstcount,
    output reg          m_write,
    output      [31:0]  m_writedata,
    output              m_read,
    input               m_waitrequest,
    input               m_readdatavalid,
    input       [31:0]  m_readdata,

    input               m_pend,                 // commands still in the register slice (avm_slice2): busy until out
    output              busy
);

assign sel = io_address[15:5] == PORT[15:5];
wire [2:0] ra = io_address[4:2];

reg  [23:0] r_dst, r_src;
reg  [15:0] r_dpitch, r_spitch, r_w, r_h;
reg  [15:0] r_color;
reg  [15:0] r_bg;

// engine state
reg         run;
reg         bpp16;
reg  [23:0] row;                                // the current row's first byte
reg  [15:0] rows;                               // rows left
reg  [23:0] a;                                  // the current byte (dword aligned after the first)
// (sys100 B5) the bytes from a's dword to one past the row's last byte, a register: it was row_end - a_dw, a 25-bit
// subtract in front of last_dw (the enable of rows / a / the bus registers). Every change of a or of the row's end
// loads it with the value the subtract gave (bit 24: the old row_end = a + width wrapping past 16 MB)
reg  [24:0] left;
reg  [31:0] fill;
// copy
reg         cp;                                 // the operation is a copy
reg         back;                               // backwards (DST > SRC)
reg  [1:0]  ci;                                 // (sys100 T3) a copy's start: clocks to go
reg  [15:0] hm1;                                // ... its rows - 1
reg  [23:0] pdd, pds;                           // ... that many destination / source rows, in bytes
always @(posedge clk) begin pdd <= hm1 * r_dpitch; pds <= hm1 * r_spitch; end
reg  [1:0]  cst;                                // 0 set up the chunk, 1 read, 2 write
reg  [23:0] srow;                               // the current source row's first byte
reg  [23:0] co;                                 // the chunk's offset in the row
reg  [8:0]  clen;                               // the chunk's length in bytes (1..256)
reg  [23:0] rd_line;                            // the next source line to request (byte address, 16-aligned)
reg  [4:0]  rd_left;                            // lines still to request
reg  [6:0]  rx;                                 // buffer index of the next arriving dword
reg  [6:0]  rx_need;                            // dwords still to arrive
reg  [2:0]  ob;                                 // beats of the burst in flight still to arrive: the next burst is
                                                // asked for only when it is 0 (mem_map may return a burst's data
                                                // before it shows the request taken if one is asked for early)
reg  [23:0] sbase;                              // the buffer's first dword (byte address)
reg         smap;                               // (PAGED) the copy's source is paged system RAM
reg  [8:0]  mtag;                               // (PAGED) the page whose entry is in mq
`ifdef BLT_BRAM
// the copy buffer: 128 dwords in two block-RAM banks (even / odd dwords), so a neighbouring pair is one read
(* ram_style = "block" *) reg [31:0] bev [0:63];
(* ram_style = "block" *) reg [31:0] bod [0:63];
reg         pr;                                 // write phase: the first pair has been read (one clock to prime)
`else
(* ram_style = "distributed" *) reg [31:0] buf0 [0:127];   // (written in its own block, no reset: LUT RAM)
`endif
// mono expand
reg         ex;                                 // the operation is a mono expand
reg         opq;                                // opaque
reg  [1:0]  est;                                // 0 set up the row, 1 load the window, 2 write, 3 the last beat
reg  [13:0] mrow;                               // the current row's first pixel: bit address in the buffer
reg  [4:0]  mt;                                 // the next pixel's bit in w0 (0 = its MSB in stream order)
reg  [8:0]  mra;                                // buffer read address (the last dword asked for)
reg  [31:0] w0, w1, w2;                         // buffer dwords: the window { w0, w1 }, w2 the next one
reg  [1:0]  lc;
reg         mr1, mr2;                           // a buffer read is on its way (mq valid when mr2)
reg  [31:0] mq;
reg         mwe;
reg  [8:0]  mwa;
reg  [3:0]  mwbe;
reg  [31:0] mwd;
reg         m_rd;
reg  [23:0] rbytes;                             // row length in bytes
reg  [31:0] wdata;

reg         w_en;
reg  [2:0]  w_ra;
wire   w_wait       = w_en && w_ra == 3'd0;        // (Q1) a start that arrives this clock
assign busy         = run || m_pend || w_wait;
assign m_burstcount = m_rd ? 3'd4 : 3'd1;
assign m_read       = m_rd;
assign m_writedata  = (cp || ex) ? wdata : fill;

function [31:0] rdreg(input [2:0] r);
    case(r)
        3'd0: rdreg = { 16'h2D42, (PAGED && EXPAND) ? 8'h06 : EXPAND ? 8'h05 : CURSOR ? 8'h04 : COPY ? 8'h03 : 8'h02, 7'd0, busy };   // version: 2 fill (memory mapped), 3 + copy, 4 + hardware cursor, 5 + mono expand
        3'd1: rdreg = { 8'd0, r_dst };
        3'd2: rdreg = { 8'd0, r_src };
        3'd3: rdreg = { r_spitch, r_dpitch };
        3'd4: rdreg = { r_h, r_w };
        3'd5: rdreg = { 16'd0, r_color };
        3'd6: rdreg = { 16'd0, r_bg };
        default: rdreg = aux;
    endcase
endfunction
assign mm_rdata = rdreg(mm_ra);                 // (a read is answered two clocks or more after a write was taken)
always @(*) io_readdata = rdreg(ra);

// register writes, from the I/O port or the memory-mapped port: only the enabled bytes
// (sys100 Q1) taken a clock later, from registers: the bus's grant and address decode were in front of the engine's start
// (a multiply for row, -0.23 at 100 MHz). `busy` and the status bit are up in the clock between.
reg  [3:0]  w_be;
reg  [31:0] w_data;
always @(posedge clk or negedge rst_n) if (!rst_n) w_en <= 1'b0; else w_en <= (io_write && io_wack && sel) || mm_write;
always @(posedge clk) begin
    w_ra   <= mm_write ? mm_ra : ra;
    w_be   <= mm_write ? mm_be : io_byteenable;
    w_data <= mm_write ? mm_wdata : io_writedata;
end
function [23:0] merge24(input [23:0] old);
    merge24 = { w_be[2] ? w_data[23:16] : old[23:16], w_be[1] ? w_data[15:8] : old[15:8],
                w_be[0] ? w_data[7:0] : old[7:0] };
endfunction
function [15:0] merge_lo(input [15:0] old);
    merge_lo = { w_be[1] ? w_data[15:8] : old[15:8], w_be[0] ? w_data[7:0] : old[7:0] };
endfunction
function [15:0] merge_hi(input [15:0] old);
    merge_hi = { w_be[3] ? w_data[31:24] : old[15:8], w_be[2] ? w_data[23:16] : old[7:0] };
endfunction

// byte enables of the dword at a for a row ending at row_end
function [3:0] bemask(input [1:0] first, input [24:0] left);   // left: bytes from the dword start to row_end
    reg [3:0] lo, hi;
    begin
        lo = 4'b1111 << first;
        hi = left >= 25'd4 ? 4'b1111 : (4'b1111 >> (3'd4 - left[2:0]));
        bemask = lo & hi;
    end
endfunction

wire [23:0] a_dw   = { a[23:2], 2'b00 };
// left for a row (or chunk) starting at byte a0 with nb (< 2**24 - 3) bytes: (a0 + nb mod 2**24) - a0's dword
function [24:0] lstart(input [23:0] a0, input [23:0] nb);
    reg [24:0] e;
    begin
        e = { 1'b0, a0 } + { 1'b0, nb };
        lstart = { e[24], nb + { 22'd0, a0[1:0] } };
    end
endfunction
// left once a moves on a dword (a_dw + 4; past FFFFFCh it wraps to 0, which flips bit 24 as the subtract did)
wire [24:0] left_4 = { left[24] ^ (a_dw == 24'hFFFFFC), left[23:0] - 24'd4 };
wire        last_dw = left <= 25'd4;
wire [23:0] wbytes = bpp16 ? { 7'd0, r_w, 1'b0 } : { 8'd0, r_w };
wire [23:0] nrow   = row + { 8'd0, r_dpitch };
// (sys100 G6) copy: the next rows, one cycle ahead (a row takes many cycles, so they are settled at its end): the bus's
// waitrequest selected these adders' operands (-0.51 at 100 MHz)
reg  [23:0] row_c, srow_c;
always @(posedge clk) begin
    row_c  <= back ? row - { 8'd0, r_dpitch } : nrow;
    srow_c <= back ? srow - { 8'd0, r_spitch } : srow + { 8'd0, r_spitch };
end

// copy: the chunk at offset co of the current rows; the dst / src byte ranges
wire [23:0] c_d0   = row + co;
wire [23:0] c_s0   = srow + co;
// the source byte for the destination dword at a_dw: sb = a_dw - c_d0 + c_s0; its buffer words k, k+1
wire [23:0] sb     = a_dw - c_d0 + c_s0;
wire [23:0] sb_rel = sb - sbase;
wire [6:0]  bk     = sb_rel[8:2];
`ifdef BLT_BRAM
// the pair read for the NEXT clock (block RAM reads take a clock): before the first beat the pair of the first
// dword, then always the pair of the dword after the one at a - one further when a beat is taken now
wire [6:0]  pk     = !m_write ? (pr ? bk + 7'd1 : bk) : (m_waitrequest ? bk + 7'd1 : bk + 7'd2);
wire [6:0]  pk1    = pk + 7'd1;
reg  [31:0] qe, qo;
reg         p0;
always @(posedge clk) begin qe <= bev[pk1[6:1]]; qo <= bod[pk[6:1]]; p0 <= pk[0]; end
wire [63:0] bpair  = p0 ? { qe, qo } : { qo, qe };              // { dword k+1, dword k }
wire [31:0] cdata  = bpair >> { sb[1:0], 3'b000 };              // (sb[1:0] is the same for the whole chunk)
`else
wire [63:0] bpair  = { buf0[bk + 7'd1], buf0[bk] };
wire [31:0] cdata  = bpair >> { sb[1:0], 3'b000 };
wire [23:0] sb_n   = sb + 24'd4;
wire [6:0]  bk_n   = bk + 7'd1;
wire [63:0] bpair_n = { buf0[bk_n + 7'd1], buf0[bk_n] };
wire [31:0] cdata_n = bpair_n >> { sb_n[1:0], 3'b000 };
`endif
// chunk lengths: forward chunks start at 0 and are 256 bytes but the last; backward ones start at the last
// 256-byte boundary below the row end
wire [23:0] fwd_len = rbytes - co;
// (sys100 T3) the chunk's length, a clock ahead of the set-up (ci: a clock after co moved)
reg  [8:0]  cl_q;
always @(posedge clk) cl_q <= fwd_len > 24'd256 ? 9'd256 : fwd_len[8:0];

// the copy buffer: written as source dwords arrive (a block of its own, no reset, so it maps to LUT RAM)
wire buf_we = COPY && run && cp && cst == 2'd1 && m_readdatavalid;
`ifdef BLT_BRAM
always @(posedge clk) if (buf_we && !rx[0]) bev[rx[6:1]] <= m_readdata;
always @(posedge clk) if (buf_we &&  rx[0]) bod[rx[6:1]] <= m_readdata;
`else
always @(posedge clk) if (buf_we) buf0[rx] <= m_readdata;
`endif

// mono expand: the bit buffer (512 dwords, one RAMB18; CPU writes registered first)
generate if (EXPAND) begin : g_mono
(* ram_style = "block" *) reg [31:0] mbuf [0:511];
always @(posedge clk) begin
    mwe <= mb_write; mwa <= mb_a; mwbe <= mb_be; mwd <= mb_wdata;
    if (mwe && mwbe[0]) mbuf[mwa][7:0]   <= mwd[7:0];
    if (mwe && mwbe[1]) mbuf[mwa][15:8]  <= mwd[15:8];
    if (mwe && mwbe[2]) mbuf[mwa][23:16] <= mwd[23:16];
    if (mwe && mwbe[3]) mbuf[mwa][31:24] <= mwd[31:24];
    mq <= mbuf[mra]; mtag <= mra;
end
end else begin : g_nomono
always @(posedge clk) mq <= 32'd0;
end endgenerate
function [31:0] bswap(input [31:0] w);           // buffer dword -> stream order (the first pixel in bit 31)
    bswap = { w[7:0], w[15:8], w[23:16], w[31:24] };
endfunction
wire [63:0] mwin   = { bswap(w0), bswap(w1) };
wire [63:0] mwsh   = mwin << mt;
wire [3:0]  nib    = mwsh[63:60];                 // the bits of the next 4 (8 bpp) / 2 (16 bpp) pixels
wire [3:0]  pbits  = bpp16 ? { nib[2], nib[2], nib[3], nib[3] } : { nib[0], nib[1], nib[2], nib[3] };  // per byte
wire [31:0] bgf    = bpp16 ? { r_bg, r_bg } : { 4{ r_bg[7:0] } };
wire [31:0] xdata  = { pbits[3] ? fill[31:24] : bgf[31:24], pbits[2] ? fill[23:16] : bgf[23:16],
                       pbits[1] ? fill[15:8]  : bgf[15:8],  pbits[0] ? fill[7:0]   : bgf[7:0] };
wire [5:0]  mt_n   = { 1'b0, mt } + (bpp16 ? 6'd2 : 6'd4);
wire [13:0] mrow_b = mrow - (bpp16 ? { 13'd0, row[1] } : { 12'd0, row[1:0] });   // bit of the row's first dword

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        ex <= 1'b0; opq <= 1'b0; est <= 2'd0; mrow <= 14'd0; mt <= 5'd0; mra <= 9'd0; lc <= 2'd0;
        mr1 <= 1'b0; mr2 <= 1'b0; w0 <= 32'd0; w1 <= 32'd0; w2 <= 32'd0;
        run <= 1'b0; m_write <= 1'b0; m_address <= 32'd0; m_byteenable <= 4'd0;
        r_dst <= 24'd0; r_src <= 24'd0; r_dpitch <= 16'd0; r_spitch <= 16'd0; r_w <= 16'd0; r_h <= 16'd0;
        r_color <= 16'd0; r_bg <= 16'd0; bpp16 <= 1'b0; fill <= 32'd0;
        row <= 24'd0; rows <= 16'd0; a <= 24'd0; left <= 25'd0;
        cp <= 1'b0; back <= 1'b0; cst <= 2'd0; ci <= 2'd0; hm1 <= 16'd0; srow <= 24'd0; co <= 24'd0; clen <= 9'd0; rd_line <= 24'd0;
        rd_left <= 5'd0; rx <= 7'd0; ob <= 3'd0; rx_need <= 7'd0; sbase <= 24'd0; m_rd <= 1'b0; rbytes <= 24'd0; wdata <= 32'd0;
        smap <= 1'b0;
`ifdef BLT_BRAM
        pr <= 1'b0;
`else
`endif
    end else begin
        if (w_en) begin
            case(w_ra)
                3'd1: r_dst <= merge24(r_dst);
                3'd2: r_src <= merge24(r_src);
                3'd3: begin r_dpitch <= merge_lo(r_dpitch); r_spitch <= merge_hi(r_spitch); end
                3'd4: begin r_w <= merge_lo(r_w); r_h <= merge_hi(r_h); end
                3'd5: r_color <= merge_lo(r_color);
                3'd6: r_bg <= merge_lo(r_bg);
                default: ;
            endcase
            if (w_ra == 3'd0 && w_be[0] && !run && w_data[1:0] == 2'd1 && r_w != 16'd0 && r_h != 16'd0) begin
                run <= 1'b1; cp <= 1'b0; ex <= 1'b0; bpp16 <= w_data[2];
                fill <= w_data[2] ? { r_color, r_color } : { 4{ r_color[7:0] } };
                row <= r_dst; rows <= r_h; a <= r_dst;
                left <= lstart(r_dst, w_data[2] ? { 7'd0, r_w, 1'b0 } : { 8'd0, r_w });
            end
            if (COPY && w_ra == 3'd0 && w_be[0] && !run && w_data[1:0] == 2'd2 && r_w != 16'd0 && r_h != 16'd0) begin : cstart
                reg [23:0] rb; reg bk_;
                rb  = w_data[2] ? { 7'd0, r_w, 1'b0 } : { 8'd0, r_w };
                bk_ = r_dst > r_src && !(PAGED && EXPAND && w_data[4]);
                run <= 1'b1; cp <= 1'b1; ex <= 1'b0; bpp16 <= w_data[2]; back <= bk_; cst <= 2'd0; rows <= r_h; rbytes <= rb;
                smap <= PAGED && EXPAND && w_data[4];
                // backwards: start at the last row; the last chunk of the row
                // (sys100 T3) the multiply in three clocks of its own (ci): rows - 1, the products, the sums (-0.34 at 100 MHz)
                row <= r_dst; srow <= r_src; ci <= 2'd3; hm1 <= r_h - 16'd1;
                co   <= bk_ ? ((rb - 24'd1) & ~24'd255) : 24'd0;
            end
            if (EXPAND && w_ra == 3'd0 && w_be[0] && !run && w_data[1:0] == 2'd3 && r_w != 16'd0 && r_h != 16'd0) begin
                run <= 1'b1; cp <= 1'b0; ex <= 1'b1; bpp16 <= w_data[2]; opq <= w_data[3]; est <= 2'd0;
                fill <= w_data[2] ? { r_color, r_color } : { 4{ r_color[7:0] } };
                row <= r_dst; rows <= r_h; a <= r_dst; mrow <= r_src[13:0];
                left <= lstart(r_dst, w_data[2] ? { 7'd0, r_w, 1'b0 } : { 8'd0, r_w });
            end
        end
        // mono expand
        mr1 <= 1'b0; mr2 <= mr1;
        if (EXPAND && run && ex) begin
            case (est)
            2'd0: begin                                  // the row: its window's first dword, the bit in it
                if (m_write && !m_waitrequest) m_write <= 1'b0;
                mt <= mrow_b[4:0]; mra <= mrow_b[13:5]; mr1 <= 1'b1; lc <= 2'd0; est <= 2'd1;
            end
            2'd1: begin                                  // load w0, w1, w2 (three reads, captured 2 clocks later)
                if (m_write && !m_waitrequest) m_write <= 1'b0;
                if (lc != 2'd3) lc <= lc + 2'd1;
                if (lc[1] == 1'b0) begin mra <= mra + 9'd1; mr1 <= 1'b1; end
                if (mr2) begin w0 <= w1; w1 <= w2; w2 <= mq; end
                if (lc == 2'd3) est <= 2'd2;
            end
            2'd2: begin                                  // one destination dword per beat
                if (mr2) w2 <= mq;
                if (!m_write || !m_waitrequest) begin
                    m_write <= (bemask(a[1:0], left) & (opq ? 4'b1111 : pbits)) != 4'd0;
                    m_address <= FB + { 8'd0, a_dw };
                    m_byteenable <= bemask(a[1:0], left) & (opq ? 4'b1111 : pbits);
                    wdata <= xdata;
                    mt <= mt_n[4:0];
                    if (mt_n[5]) begin                   // the window moves on a dword
                        w0 <= w1; w1 <= w2;
                        if (!last_dw) begin mra <= mra + 9'd1; mr1 <= 1'b1; end
                    end
                    if (!last_dw) begin a <= a_dw + 24'd4; left <= left_4; end
                    else if (rows == 16'd1) est <= 2'd3;
                    else begin                           // the next row
                        rows <= rows - 16'd1;
                        row <= nrow; a <= nrow; left <= lstart(nrow, wbytes);
                        mrow <= mrow + { r_spitch[10:0], 3'b000 };
                        est <= 2'd0;
                    end
                end
            end
            default: if (!m_write || !m_waitrequest) begin m_write <= 1'b0; run <= 1'b0; ex <= 1'b0; end
            endcase
        end
        // fill: a is the dword on the bus (m_write); when the bus takes it, the next one goes up in the same cycle
        // copy
        if (PAGED && EXPAND && run && cp && smap) mra <= rd_line[20:12];   // (paged: the next line's page entry)
        if (ci != 2'd0) begin
            ci <= ci - 2'd1;
            if (ci == 2'd2 && back) begin row <= row + pdd; srow <= srow + pds; end
        end
        if (run && cp && ci == 2'd0) begin
            case (cst)
            2'd0: begin                                  // set up the chunk at co: its length, the lines to read
                begin : cset
                    reg [8:0] l; reg [23:0] s0, s1;
                    l = cl_q;
                    // (backward: co is a 256-byte boundary, the chunk runs to min(co + 256, row end))
                    s0 = srow + co;
                    s1 = s0 + { 15'd0, l } - 24'd1;
                    clen <= l;
                    rd_line <= { s0[23:4], 4'd0 };
                    rd_left <= s1[23:4] - s0[23:4] + 5'd1;
                    rx_need <= { s1[23:4] - s0[23:4] + 5'd1, 2'b00 };
                    sbase <= { s0[23:4], 4'd0 };
                    rx <= 7'd0; ob <= 3'd0;
                    if (smap) begin                     // (paged: state 1 asks for every line, once its page is looked up)
                        rd_left <= s1[23:4] - s0[23:4] + 5'd1;
                        rd_line <= { s0[23:4], 4'd0 };
                    end else begin
                    m_rd <= 1'b1; m_address <= FB + { 8'd0, s0[23:4], 4'd0 }; m_byteenable <= 4'b1111;
                    rd_left <= s1[23:4] - s0[23:4];     // (this request is the first)
                    rd_line <= { s0[23:4], 4'd0 } + 24'd16;
                    end
                    cst <= 2'd1;
                end
            end
            2'd1: begin                                  // read: one line burst at a time, dwords into the buffer
                if (m_rd && !m_waitrequest) begin
                    m_rd <= 1'b0; ob <= 3'd4;
                end else if (!m_rd && ob == 3'd0 && rd_left != 5'd0 && (!smap || mtag == rd_line[20:12])) begin
                    m_rd <= 1'b1; m_byteenable <= 4'b1111;
                    m_address <= smap ? { mq[31:12], rd_line[11:0] } : FB + { 8'd0, rd_line };
                    rd_line <= rd_line + 24'd16; rd_left <= rd_left - 5'd1;
                end
                if (m_readdatavalid && !(m_rd && !m_waitrequest)) ob <= ob - 3'd1;
                if (m_readdatavalid) begin
                    rx <= rx + 7'd1; rx_need <= rx_need - 7'd1;
                    if (rx_need == 7'd1) begin           // the chunk is in: write it
`ifdef BLT_BRAM
                        cst <= 2'd2; pr <= 1'b0;
`else
                        cst <= 2'd2;
`endif
                        a <= c_d0; left <= lstart(c_d0, { 15'd0, clen });
                    end
                end
            end
            2'd3: begin                                  // (sys100 P8) the chunk is done: the next chunk / row / the end, a clock
                cst <= 2'd0; ci <= 2'd1;                 // after its last beat (the bus's grant was these registers' enable)
                if (!back && co + 24'd256 < rbytes) co <= co + 24'd256;
                else if (back && co != 24'd0) co <= co - 24'd256;
                else if (rows == 16'd1) run <= 1'b0;
                else begin
                    rows <= rows - 16'd1;
                    row  <= row_c;
                    srow <= srow_c;
                    co   <= back ? ((rbytes - 24'd1) & ~24'd255) : 24'd0;
                end
            end
            default: begin                               // write the chunk: dst dword at a, one per beat
                if (!m_write || !m_waitrequest) begin
`ifdef BLT_BRAM
                    if (!m_write && !pr) pr <= 1'b1;     // (the first pair is being read)
                    else if (!m_write) begin
`else
                    if (!m_write) begin
`endif
                        m_write <= 1'b1;
                        m_address <= FB + { 8'd0, a_dw };
                        m_byteenable <= bemask(a[1:0], left);
                        wdata <= cdata;
                    end else if (!last_dw) begin
                        a <= a_dw + 24'd4; left <= left_4;
                        m_address <= FB + { 8'd0, a_dw + 24'd4 };
                        m_byteenable <= bemask(2'd0, left - 25'd4);
`ifdef BLT_BRAM
                        wdata <= cdata;                  // (the pair read for the next dword)
`else
                        wdata <= cdata_n;
`endif
                    end else begin                       // the chunk is done: the next chunk / row / the end
                        m_write <= 1'b0; cst <= 2'd3;
                    end
                end
            end
            endcase
        end
        if (run && !cp && !ex && (!m_write || !m_waitrequest)) begin
            if (!m_write) begin                          // the first beat
                m_write <= 1'b1;
                m_address <= FB + { 8'd0, a_dw };
                m_byteenable <= bemask(a[1:0], left);
            end else if (!last_dw) begin
                a <= a_dw + 24'd4; left <= left_4;
                m_address <= FB + { 8'd0, a_dw + 24'd4 };
                m_byteenable <= bemask(2'd0, left - 25'd4);
            end else if (rows == 16'd1) begin
                run <= 1'b0; m_write <= 1'b0;
            end else begin                               // the next row
                rows <= rows - 16'd1;
                row <= nrow; a <= nrow; left <= lstart(nrow, wbytes);
                m_address <= FB + { 8'd0, nrow[23:2], 2'b00 };
                m_byteenable <= bemask(nrow[1:0], { 1'b0, wbytes } + { 23'd0, nrow[1:0] });
            end
        end
    end
end

endmodule
