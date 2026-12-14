// Our VGA, CPU side (docs/VGA_OWN.md): registers, the CPU's data path into VGA memory, DAC, font copy.
// Our VGA's register file and CPU data path (it replaced ao486's vga.v + vga_bridge); the picture is drawn by vga_render.
//
// Everything here runs on the system clock (clk, 50 MHz; 60 with SYS60):
//   m_*  VGA memory window from mem_map's VGA port: byte addresses A0000-BFFFF, 32-bit data with byteenable,
//        bursts of 1..4 words (as vga_bridge took them).
//   i_*  I/O ports 3B0-3DF (dword address + byteenable; each enabled byte is one port, low lane first).
//   d_*  DDR3 master (Avalon, 32-bit, bursts of 4 = one 16-byte DDR line) into the memory port of
//        ddr3_bridge (shared with mem_map's sdram port by vga_mem_mux in vga_ports.v).
//
// VGA memory (256 KB) lives in DDR3 at DDR_BASE, plane-interleaved: VGA address W (0..FFFFh, the address inside
// a plane) is the dword at DDR_BASE + 4*W, byte p = plane p. One dword = the four latches: a CPU read is one
// dword read (latches = all four planes), a CPU write is one dword write with byte enables = the planes written.
// The write data never needs the old memory contents: every write mode writes whole plane bytes, the bits the
// bit mask keeps come from the latches, as on a real VGA.
// Writes are posted (the CPU goes on at once; the dword is pushed to DDR3 while the next command waits); the
// lanes of one CPU access that land in the same VGA address (chain-4: 4 bytes -> one dword; odd/even: 2) are
// merged into one DDR write. Reads fetch the whole DDR line (4 VGA addresses) into a one-line read cache (LUT RAM),
// which writes keep up to date; the next lanes / reads of the same line are served from it.
// Area (the chip is full): the write data path is one plane byte per clock (a lane takes one clock per plane it
// writes: chain-4 1, planar up to 4 - posted, so the CPU does not wait); register read-back comes from a LUT-RAM
// copy of the bytes written (+ per-register masks), so only the bits the renderer and the data path use are
// flip-flops.
// Commands are taken one at a time and a command's lanes are finished (with the register values of that time)
// before the next I/O or memory command is taken, so I/O and memory stay in program order.
//
// Behaviour follows vga.v (same register reset values, same memory map / chain-4 / odd/even decoding, same
// read-back values), except (docs/VGA_OWN.md, "Differences from vga.v"):
//   - the character map select (sequencer 3) is kept (vga.v cleared it the cycle after a write);
//   - write mode 3 applies the logical function (vga.v ignored it there);
//   - 3B4 reads the CRTC index in mono mode (vga.v returned FFh);
//   - a DAC data write always goes to the write index (vga.v used the read index after a 3C7 write);
//   - B7FFFh is outside the B8000h window (vga.v took it as B8000h + 7FFFh).
//
// Font copy for the text renderer (vga_render): 2 slots x 8 KB of block RAM (slot 0 = character map A,
// slot 1 = map B when it differs from A). Each slot follows one 8 KB map of plane 2: the CPU's plane-2 writes
// into that map are snooped into it. When the map select names a map a slot does not hold, the slot is
// reloaded from DDR3 (2048 line reads, about 1 ms; CPU commands go first).
module vga_core #(
    parameter [31:0] DDR_BASE = 32'h0900_0000    // DDR3 byte address of VGA memory (256 KB)
)(
    input               clk,
    input               rst_n,

    // ---- VGA memory window (mem_map vga master)
    input       [31:0]  m_address,
    input       [3:0]   m_byteenable,
    input               m_read,
    input               m_write,
    input       [31:0]  m_writedata,
    input       [2:0]   m_burstcount,
    output              m_waitrequest,
    output reg          m_readdatavalid,
    output      [31:0]  m_readdata,

    // ---- I/O 3B0-3DF
    input       [15:0]  i_address,
    input       [3:0]   i_byteenable,
    input               i_read,
    input               i_write,
    input       [31:0]  i_writedata,
    output              i_waitrequest,
    output reg          i_readdatavalid,
    output      [31:0]  i_readdata,

    // ---- DDR3 master
    output      [31:0]  d_address,
    output      [3:0]   d_byteenable,
    output              d_read,
    output              d_write,
    output      [31:0]  d_writedata,
    output      [2:0]   d_burstcount,
    input               d_waitrequest,
    input               d_readdatavalid,
    input       [31:0]  d_readdata,

    // ---- to the renderer (quasi-static register values, clk domain)
    output reg          seq_8dot,               // sequencer 1 bit 0: 8-dot characters
    output reg          seq_dotdiv,             // sequencer 1 bit 3: dot clock / 2
    output              seq_blank,              // screen off or sequencer in reset
    output reg  [7:0]   crtc_htotal,
    output reg  [7:0]   crtc_hde,
    output reg  [7:0]   crtc_hbs,
    output reg  [5:0]   crtc_hbe,
    output reg  [7:0]   crtc_hrs,
    output reg  [1:0]   crtc_hskew,
    output reg  [4:0]   crtc_hre,
    output reg  [9:0]   crtc_vtotal,
    output reg  [9:0]   crtc_vrs,
    output reg  [3:0]   crtc_vre,
    output reg  [9:0]   crtc_vde,
    output reg  [9:0]   crtc_vbs,
    output reg  [7:0]   crtc_vbe,
    output reg          crtc_dscan,
    output reg  [4:0]   crtc_preset,
    output reg  [4:0]   crtc_rowmax,
    output reg  [4:0]   crtc_uline,
    output reg          crtc_curoff,
    output reg  [4:0]   crtc_curstart,
    output reg  [4:0]   crtc_curend,
    output reg  [1:0]   crtc_curskew,
    output reg  [15:0]  crtc_start,
    output reg  [1:0]   crtc_bpan,
    output reg  [7:0]   crtc_offset,
    output reg  [15:0]  crtc_curaddr,
    output reg          crtc_dword,
    output reg          crtc_byte,
    output reg          crtc_bit0,
    output reg          crtc_bit13,
    output reg          crtc_bit14,
    output reg          crtc_syncen,
    output reg  [9:0]   crtc_lcmp,
    output reg  [1:0]   gc_shift,
    output reg          at_8bit,
    output reg          at_b54en,
    output reg  [1:0]   at_b76,
    output reg  [1:0]   at_b54,
    output reg          at_panlc,               // pixel panning reset at the line compare
    output reg  [3:0]   at_pan,
    output reg          at_blink,
    output reg          at_9same,               // line graphics: the 9th dot repeats the 8th
    output reg          at_gfx,
    output reg  [7:0]   at_overscan,
    output reg  [3:0]   at_mask,
    output reg          at_venable,             // attribute index bit 5: video on
    input       [3:0]   at_pal_ra,              // the 16 palette registers (LUT RAM, read port for the renderer)
    output      [5:0]   at_pal_q,
    output reg          misc_vpol,              // misc output bit 7 (vsync polarity)
    output reg          misc_hpol,
    output reg  [1:0]   misc_clksel,            // pixel clock select (0: 25.175 MHz, 1: 28.322 MHz)
    output              font_same,              // character maps A and B are the same (slot 0 for both)

    // ---- font / DAC read ports for the renderer (clk_px)
    input               clk_px,
    input       [13:0]  font_ra,                // { slot, character, row }
    output reg  [7:0]   font_q,
    input       [7:0]   pal_ra,
    output reg  [17:0]  pal_q,                  // { R, G, B }, 6 bits each

    // ---- status from the renderer (clk_px; synchronized here)
    input               st_vretrace,
    input               st_blank
);

// ================================================================ registers (flip-flops: what the renderer / data path use)
reg [2:0]  seq_idx;
reg        seq_async_n, seq_sync_n, seq_scroff;
reg [3:0]  seq_mapmask;
reg [2:0]  seq_cmap_a, seq_cmap_b;
reg        seq_256k, seq_oedis, seq_chain4;
reg [4:0]  crtc_idx;
reg        crtc_protect;
reg [3:0]  gc_idx;
reg [3:0]  gc_setmap, gc_enmap, gc_cmpmap, gc_dontcare;
reg [1:0]  gc_func, gc_rmap, gc_wmode, gc_sysmem;
reg [2:0]  gc_rot;
reg [7:0]  gc_bitmask;
reg        gc_rmode;
reg [4:0]  at_idx;
reg        at_ff;
(* ram_style = "distributed" *) reg [5:0] at_palr [0:15];
reg        misc_oepage, misc_enram, misc_color;
reg [7:0]  dac_widx, dac_ridx;
reg        dac_isread;
reg [11:0] dac_wbuf;
reg [1:0]  dac_cnt;

assign seq_blank = seq_scroff || !seq_sync_n || !seq_async_n;
assign at_pal_q  = at_palr[at_pal_ra];

// status from the renderer
(* ASYNC_REG = "TRUE" *) reg [1:0] vr_s, bl_s;
always @(posedge clk) begin vr_s <= { vr_s[0], st_vretrace }; bl_s <= { bl_s[0], st_blank }; end

// ---------------------------------------------------------------- register read-back
// rb[a] (block RAM) holds the last byte written to indexed register a: CRTC 00-1F, GC 20-2F, sequencer 30-37,
// attribute 10h-17h at 38-3F, attribute palette 0-F at 40-4F (6 bits).
// Read value = (value & and) | or, the masks per address (stored with it, never written) from vga.v's
// read-back (unimplemented bits read 0).
// The contents start as vga.v's reset values (FPGA init); a later system reset leaves them (the BIOS rewrites
// every register before it reads any back).
(* ram_style = "block" *) reg [23:0] rb [0:127];  // { and mask, or mask, value }
reg [23:0] rb_qr;                               // rb[rb_a], read in S_IOA, there in S_IOB
reg [7:0] dac_mask;
function [15:0] rb_mask(input [6:0] a);     // { and, or }
    case (a)
        6'h03: rb_mask = 16'h7F80;
        6'h08: rb_mask = 16'h7F00;  6'h0A: rb_mask = 16'h3F00;  6'h0B: rb_mask = 16'h7F00;
        6'h14: rb_mask = 16'h7F00;  6'h17: rb_mask = 16'hEF00;
        6'h20, 6'h21, 6'h22, 6'h26, 6'h27: rb_mask = 16'h0F00;
        6'h23: rb_mask = 16'h1F00;  6'h24: rb_mask = 16'h0300;  6'h25: rb_mask = 16'h7B00;  6'h28: rb_mask = 16'hFF00;
        6'h30: rb_mask = 16'h0300;  6'h31: rb_mask = 16'h3D00;  6'h32: rb_mask = 16'h0F00;  6'h33: rb_mask = 16'h3F00;
        6'h34: rb_mask = 16'h0E00;
        6'h38: rb_mask = 16'hEF00;  6'h39: rb_mask = 16'hFF00;  6'h3A, 6'h3B, 6'h3C: rb_mask = 16'h0F00;
        default: rb_mask = (a < 7'h19) ? 16'hFF00 : a[6] ? 16'h3F00 : 16'h0000;   // CRTC 00-18, palette; else 0
    endcase
endfunction
integer ri;
initial begin
    for (ri = 0; ri < 128; ri = ri + 1) rb[ri] = { rb_mask(ri), 8'h00 };
    rb[7'h00][7:0] = 8'd95;  rb[7'h01][7:0] = 8'd79;  rb[7'h02][7:0] = 8'd80;  rb[7'h03][7:0] = 8'd2;   rb[7'h04][7:0] = 8'd84;
    rb[7'h05][7:0] = 8'h80;  rb[7'h06][7:0] = 8'hBF;  rb[7'h07][7:0] = 8'h1F;  rb[7'h08][7:0] = 8'h00;  rb[7'h09][7:0] = 8'h41;
    rb[7'h10][7:0] = 8'h9C;  rb[7'h11][7:0] = 8'h8E;  rb[7'h12][7:0] = 8'h8F;  rb[7'h13][7:0] = 8'd40;  rb[7'h14][7:0] = 8'h40;
    rb[7'h15][7:0] = 8'h96;  rb[7'h16][7:0] = 8'd185; rb[7'h17][7:0] = 8'hA3;  rb[7'h18][7:0] = 8'hFF;
    rb[7'h25][7:0] = 8'h40;  rb[7'h26][7:0] = 8'h05;  rb[7'h27][7:0] = 8'h0F;  rb[7'h28][7:0] = 8'hFF;
    rb[7'h30][7:0] = 8'h03;  rb[7'h31][7:0] = 8'h01;  rb[7'h32][7:0] = 8'h0F;  rb[7'h34][7:0] = 8'h0E;
    rb[7'h38][7:0] = 8'h41;  rb[7'h3A][7:0] = 8'h0F;
end

// ================================================================ font RAM (16K x 8)
// (DAC RAM: after the I/O decode below)

(* ram_style = "block" *) reg [7:0] font_ram [0:16383];
wire       font_we;                             // (driven from the state, below)
wire [13:0] font_wa;
wire [7:0] font_wd;
always @(posedge clk) if (font_we) font_ram[font_wa] <= font_wd;
always @(posedge clk_px) font_q <= font_ram[font_ra];

// character map bases (VGA address bits 15:13 in plane 2), as vga.v decodes them
function [2:0] cmap_base(input [2:0] idx, input m256);
    cmap_base = m256 ? { idx[1:0], idx[2] } : { 2'b00, idx[2] };
endfunction
wire [2:0] base_a = cmap_base(seq_cmap_a, seq_256k);
wire [2:0] base_b = cmap_base(seq_cmap_b, seq_256k);
assign font_same = base_a == base_b;
reg  [2:0] slot_base0, slot_base1;              // what each font slot holds
wire       need0 = slot_base0 != base_a;
wire       need1 = !font_same && slot_base1 != base_b;

// ================================================================ command state machine
localparam S_IDLE = 4'd0, S_MLANE = 4'd1, S_EMIT = 4'd2, S_RDREQ = 4'd3, S_RDWAIT = 4'd4, S_MRESP = 4'd5,
           S_IOA = 4'd6, S_IOB = 4'd7, S_IORESP = 4'd8, S_FREQ = 4'd9, S_FWAIT = 4'd10, S_RD2 = 4'd12;
reg [3:0]  state;
reg [3:0]  emit_ret;
reg        cur_read;
reg [14:0] cur_word;                            // dword address of the current beat (A0000h-based / port >> 2)
reg [3:0]  cur_be, lanes;
reg [31:0] cur_wdata, cur_rdata;
reg [2:0]  rd_left;                             // read beats still to answer (incl. the current one)
reg        wr_burst;                            // inside a multi-beat memory write burst
reg [2:0]  wr_left;
reg [1:0]  beat;                                // DDR read beat counter

// font snoop, second slot: written the clock after the first (both slots follow the map)
reg        sn2_v;
reg [12:0] sn2_a;
reg [7:0]  sn2_d;
// write merge buffer: one VGA address. It stays open across commands: S_EMIT hands it to the posted write (wq_*)
// when a write lane needs another address, a memory read is waiting (reads go to DDR / the read buffer: written data
// first), a font reload is due, or it has been idle for 8 clocks (acc_age).
reg        acc_v;
reg [15:0] acc_addr;
reg [31:0] acc_data;
reg [3:0]  acc_be;
reg [2:0]  acc_age;
// posted write: drives the DDR write on its own while the machine goes on. The machine's DDR reads (miss, font) and
// a prefetch's start wait until it (and the merge buffer) is empty, so DDR sees every read after the writes before it.
// Two entries: wq_* (the head, on the DDR port) and wq2_*; a hand-over needs only wq2 empty (a register: the
// bridge's waitrequest does not reach the lane logic).
reg        wq_v, wq2_v;
reg [15:0] wq_addr, wq2_addr;
reg [31:0] wq_data, wq2_data;
reg [3:0]  wq_be, wq2_be;
// read buffer: 4 DDR lines (line = VGA addresses { line, 0..3 }), direct mapped on line[1:0] (block RAM: a read
// lane takes one more clock). A miss fetches its line (S_RDREQ); after two reads in the same or the next line, the
// prefetcher (pf_*) fetches the next two lines while the machine is idle (text mode uses every second VGA address,
// chain-4 every fourth: one line holds 2 text cells / one chain-4 dword, so sequential reads miss every line).
// Ordering: the machine's own DDR accesses (write, miss, font) wait while a prefetch is out, so DDR sees them in
// order; a CPU write into a held line drops it, into the line being prefetched marks it (pf_kill: not kept), and
// stops the prefetching until two sequential reads again. The latches load only on the CPU's reads (S_RD2).
reg [3:0]  rb_v;
reg [13:0] rb_line [0:3];
(* ram_style = "block" *) reg [31:0] rbm [0:15];
reg [31:0] rword;                               // rbm[{ vline[1:0], vaddr[1:0] }], read in S_MLANE, there in S_RD2
reg [13:0] rd_line;                             // the line a miss fetches
reg        pf_busy, pf_req, pf_kill;            // a prefetch is out / its command not yet taken / written meanwhile
reg [13:0] pf_line;
reg [1:0]  pf_beat;
reg        lr_v, lr_seq;                        // the last read's line, and "the reads are sequential"
reg [13:0] lr_line;
reg [31:0] latch;                               // the four latches, plane p in byte p

// font reload
reg        f_busy, f_slot;
reg [2:0]  f_base;
reg [10:0] f_idx;                               // DDR line within the 8 KB map

// the map each slot follows: what it holds, or during its reload the map being loaded
wire [2:0] fol0 = (f_busy && !f_slot) ? f_base : slot_base0;
wire [2:0] fol1 = (f_busy &&  f_slot) ? f_base : slot_base1;
wire       snoop0 = acc_be[2] && acc_addr[15:13] == fol0;
wire       snoop1 = acc_be[2] && acc_addr[15:13] == fol1;

// m_waitrequest comes from the state alone (low whenever idle, a request or not): the bus arbiters' waitrequest
// chain (darb -> parb -> mem_map -> here -> mem_map -> arb / dma) does not pass through the request (90 MHz).
// A memory read taken with the merge buffer open hands it over first (its read lane, S_EMIT). I/O waits while the
// buffer is handed over for its age / a reload.
wire acc_flush = acc_v && (acc_age == 3'd7 || f_busy || need0 || need1);
wire take_m = state == S_IDLE && (m_write || m_read);
wire take_i = state == S_IDLE && !(m_read || m_write) && !acc_flush && (i_read || i_write);
assign m_waitrequest = state != S_IDLE;
assign i_waitrequest = !take_i;
assign m_readdata = cur_rdata;
assign i_readdata = cur_rdata;

// DDR3 master: driven straight from the state
// (the posted write and the machine's reads wait while a prefetch is out; the reads also wait for the posted write)
wire   m_ddr        = !pf_busy;
wire   m_rd_ok      = !pf_busy && !wq_v;
assign d_write      = wq_v && m_ddr;
assign d_read       = pf_req || ((state == S_RDREQ || state == S_FREQ) && m_rd_ok);
assign d_address    = DDR_BASE + (pf_req ? { 14'd0, pf_line, 4'd0 } :
                                  wq_v               ? { 14'd0, wq_addr, 2'b00 } :
                                  (state == S_RDREQ) ? { 14'd0, rd_line, 4'd0 } :
                                                       { 14'd0, f_base, f_idx, 4'd0 });
assign d_byteenable = (wq_v && !pf_req) ? wq_be : 4'hF;
assign d_burstcount = (wq_v && !pf_req) ? 3'd1 : 3'd4;
assign d_writedata  = wq_data;
wire   wq_take      = d_write && !d_waitrequest;

wire [1:0] lane = lanes[0] ? 2'd0 : lanes[1] ? 2'd1 : lanes[2] ? 2'd2 : 2'd3;
wire [7:0] lbyte = cur_wdata[lane*8 +: 8];

// ---------------------------------------------------------------- memory lane decode (vga.v's address logic)
wire [16:0] off = { cur_word[14:0], lane };     // A0000h-based byte offset
wire oob = (gc_sysmem == 2'd1 && off > 17'h0FFFF) ||
           (gc_sysmem == 2'd2 && (off < 17'h10000 || off > 17'h17FFF)) ||
           (gc_sysmem == 2'd3 && off < 17'h18000);
wire [15:0] red = (gc_sysmem == 2'd1) ? off[15:0] : (gc_sysmem[1]) ? { 1'b0, off[14:0] } : off[15:0];
wire [15:0] vaddr = seq_chain4 ? { red[15:2], 2'b00 } : !seq_oedis ? { red[15:1], 1'b0 } : red;

// write: in one clock, all lanes of the command at the lowest lane's VGA address (wgrp: chain 4 - all four, lane j
// writes plane j; odd/even - the lane pair, the even byte planes 0 / 2, the odd 1 / 3; planar - the lane alone, all
// planes; no two lanes of a group write the same plane), every enabled plane (wbe) at once. (oob is the same for
// every lane of a dword: the window bounds are dword aligned.)
wire [3:0] wgrp = seq_chain4 ? lanes : !seq_oedis ? (lanes & (lane[1] ? 4'b1100 : 4'b0011)) : (4'b0001 << lane);
wire [3:0] gpl  = seq_chain4 ? wgrp :
                  !seq_oedis ? ({ 2{ lane[1] ? wgrp[3] : wgrp[1], lane[1] ? wgrp[2] : wgrp[0] } }) : 4'b1111;
wire [3:0] wbe  = (misc_enram ? seq_mapmask : 4'b0000) & gpl;   // the planes this group writes
wire [3:0] lanes_rest = lanes & ~wgrp;          // the command's lanes after this group
// per plane: rotate, set/reset, function, bit mask, from the byte of the lane that writes the plane
wire [31:0] wdat;
genvar gp;
generate for (gp = 0; gp < 4; gp = gp + 1) begin : wpl
    wire [1:0] sl  = seq_chain4 ? gp[1:0] : !seq_oedis ? { lane[1], gp[0] } : lane;
    wire [7:0] sb  = cur_wdata[sl*8 +: 8];
    wire [7:0] rot = (sb >> gc_rot) | (sb << (4'd8 - { 1'b0, gc_rot }));
    wire [7:0] pl  = latch[gp*8 +: 8];
    wire [7:0] wm  = (gc_wmode == 2'd3) ? (rot & gc_bitmask) : gc_bitmask;
    wire [7:0] src = (gc_wmode == 2'd3) ? { 8{ gc_setmap[gp] } } : (gc_wmode == 2'd2) ? { 8{ sb[gp] } } :
                     gc_enmap[gp] ? { 8{ gc_setmap[gp] } } : rot;
    wire [7:0] alu = (gc_func == 2'd1) ? (src & pl) : (gc_func == 2'd2) ? (src | pl) :
                     (gc_func == 2'd3) ? (src ^ pl) : src;
    assign wdat[gp*8 +: 8] = (gc_wmode == 2'd1) ? pl : (wm & alu) | (~wm & pl);
end endgenerate

// read: the dword at vaddr (from the read cache) and the byte the CPU gets
wire [13:0] vline  = vaddr[15:2];
wire [1:0]  vs     = vline[1:0];
wire        rc_hit = rb_v[vs] && rb_line[vs] == vline;
wire [7:0]  cmp1 = ~((gc_dontcare[0] ? (rword[7:0]   ^ { 8{ gc_cmpmap[0] } }) : 8'h00) |
                     (gc_dontcare[1] ? (rword[15:8]  ^ { 8{ gc_cmpmap[1] } }) : 8'h00) |
                     (gc_dontcare[2] ? (rword[23:16] ^ { 8{ gc_cmpmap[2] } }) : 8'h00) |
                     (gc_dontcare[3] ? (rword[31:24] ^ { 8{ gc_cmpmap[3] } }) : 8'h00));
wire [1:0]  rplane = seq_chain4 ? red[1:0] : !seq_oedis ? { 1'b0, red[0] } : gc_rmap;
wire [7:0]  rbyte = (!seq_chain4 && gc_rmode) ? cmp1 : rword[rplane*8 +: 8];

// read buffer fills: a miss (S_RDWAIT) or a prefetch (never both: the machine waits while a prefetch is out)
wire        rc_fill = state == S_RDWAIT && d_readdatavalid;
wire        pf_fill = pf_busy && !pf_req && d_readdatavalid;
// a write group goes into the merge buffer: merging (same VGA address), or handing the buffer over in the same clock
// (hand_now: the posted write free, and not a second-slot snoop still to write while this one snoops too)
wire        snoop_blk = sn2_v && (snoop0 || snoop1);
wire        hand_ok = !wq2_v && !snoop_blk;
wire        lane_w  = state == S_MLANE && lanes != 4'd0 && !cur_read && !oob && wbe != 4'd0 &&
                      (!acc_v || acc_addr == vaddr || hand_ok);
wire        hand_now = lane_w && acc_v && acc_addr != vaddr;
wire        hand    = hand_now || (state == S_EMIT && hand_ok);  // the merge buffer goes to the posted write
wire        pf_hitw = lane_w && pf_busy && pf_line == vline;    // a write into the line being prefetched
always @(posedge clk) begin
    if (rc_fill) rbm[{ rd_line[1:0], beat }] <= d_readdata;
    else if (pf_fill) rbm[{ pf_line[1:0], pf_beat }] <= d_readdata;
    rword <= rbm[{ vs, vaddr[1:0] }];
end
// prefetch: the first of the next two lines not held, while the machine is idle and the reads are sequential
wire [13:0] pw1 = lr_line + 14'd1, pw2 = lr_line + 14'd2;
wire        ph1 = rb_v[pw1[1:0]] && rb_line[pw1[1:0]] == pw1;
wire        ph2 = rb_v[pw2[1:0]] && rb_line[pw2[1:0]] == pw2;
wire [13:0] pw  = ph1 ? pw2 : pw1;

// ---------------------------------------------------------------- I/O lane decode
wire [15:0] port = { cur_word[13:0], lane };
wire        blk_b = port[5:4] == 2'b11, blk_c = port[5:4] == 2'b00, blk_d = port[5:4] == 2'b01;   // (3B0h-3DFh only)
wire [3:0]  pa = port[3:0];
wire        ignored = (misc_color && blk_b) || (!misc_color && blk_d);
wire        crtc_blk = blk_b || blk_d;
wire        io_w = state == S_IOB && !cur_read && !ignored;
// the read-back address of the data port being accessed
wire [6:0]  rb_a = crtc_blk ? { 2'b00, crtc_idx } : (pa == 4'hF) ? { 3'b010, gc_idx } :
                   (pa == 4'h5) ? { 4'b0110, seq_idx } : !at_idx[4] ? { 3'b100, at_idx[3:0] } : { 4'b0111, at_idx[2:0] };
wire [7:0]  rb_q = (rb_qr[7:0] & rb_qr[23:16]) | rb_qr[15:8];
// a write to the read-back copy: the data ports (not write-protected CRTC registers; attribute 10h-14h)
wire        rb_we = io_w && ((crtc_blk && pa == 4'h5 && (!crtc_protect || crtc_idx >= 5'd8)) ||
                             (blk_c && (pa == 4'hF || pa == 4'h5)) ||
                             (blk_c && pa == 4'h0 && at_ff && (!at_idx[4] || at_idx[3:0] < 4'h5)));
always @(posedge clk) begin
    if (rb_we) rb[rb_a][7:0] <= lbyte;
    rb_qr <= rb[rb_a];
end
// DAC RAM (256 x 18): CPU port on clk, the renderer's on clk_px
(* ram_style = "block" *) reg [17:0] dac_ram [0:255];
wire       dac_we = io_w && blk_c && pa == 4'h9 && dac_cnt == 2'd2;
reg [17:0] dac_qa;                              // port A read: dac_ram[dac_ridx] (one cycle late)
always @(posedge clk) begin
    if (dac_we) dac_ram[dac_widx] <= { dac_wbuf, lbyte[5:0] };
    dac_qa <= dac_ram[dac_ridx];
end
always @(posedge clk_px) pal_q <= dac_ram[pal_ra];

reg [7:0] io_rbyte;                             // what a read of `port` returns (before its side effects)
always @(*) begin
    io_rbyte = 8'h00;
    if (ignored) io_rbyte = 8'hFF;
    else if (blk_c) case (pa)
        4'h0: io_rbyte = at_ff ? 8'h00 : { 2'b0, at_venable, at_idx };
        4'h1: io_rbyte = (!at_idx[4] || at_idx[3:0] < 4'h5) ? rb_q : 8'h00;
        4'h2: io_rbyte = 8'h10;                 // input status 0
        4'h4: io_rbyte = { 5'd0, seq_idx };
        4'h5: io_rbyte = rb_q;
        4'h6: io_rbyte = dac_mask;
        4'h7: io_rbyte = { 6'd0, dac_isread ? 2'b11 : 2'b00 };
        4'h8: io_rbyte = dac_widx;
        4'h9: io_rbyte = !dac_isread ? 8'h3F :
                         (dac_cnt == 2'd0) ? { 2'b0, dac_qa[17:12] } :
                         (dac_cnt == 2'd1) ? { 2'b0, dac_qa[11:6] } : { 2'b0, dac_qa[5:0] };
        4'hC: io_rbyte = { misc_vpol, misc_hpol, misc_oepage, 1'b0, misc_clksel, misc_enram, misc_color };
        4'hE: io_rbyte = { 4'd0, gc_idx };
        4'hF: io_rbyte = rb_q;
        default: io_rbyte = 8'h00;
    endcase else case (pa)                      // 3Bx / 3Dx
        4'h4: io_rbyte = { 3'b0, crtc_idx };
        4'h5: io_rbyte = (crtc_idx == 5'h07) ? { rb_q[7:5], crtc_lcmp[8], rb_q[3:0] } : rb_q;
        4'hA: io_rbyte = { 4'b0, vr_s[1], 2'b0, bl_s[1] };     // input status 1
        default: io_rbyte = 8'hFF;
    endcase
end

// the byte a read lane returns (one copy for all lanes) and the byte a write lane writes, each into its lane
(* keep = "true" *) wire [7:0] rd_byte = (state == S_IOB) ? io_rbyte : (state == S_RD2) ? rbyte : 8'hFF;
wire rd_we = (state == S_IOB && cur_read) || state == S_RD2 || (state == S_MLANE && cur_read && lanes != 4'd0 && oob);
always @(posedge clk) begin
    if (rd_we) cur_rdata[lane*8 +: 8] <= rd_byte;
    if (lane_w) begin
        if (wbe[0]) acc_data[7:0]   <= wdat[7:0];
        if (wbe[1]) acc_data[15:8]  <= wdat[15:8];
        if (wbe[2]) acc_data[23:16] <= wdat[23:16];
        if (wbe[3]) acc_data[31:24] <= wdat[31:24];
    end
end

// font copy writes: the snoop (when a plane-2 byte is handed to the posted write; the second slot the next clock, sn2_*
// - a reload reads DDR only after the posted write is out) and the reload (each DDR beat's plane-2 byte)
wire   f_fill = state == S_FWAIT && d_readdatavalid;
assign font_we = f_fill || sn2_v || (hand && (snoop0 || snoop1));
assign font_wa = f_fill ? { f_slot, f_idx, beat } : sn2_v ? { 1'b1, sn2_a } : { !snoop0, acc_addr[12:0] };
assign font_wd = f_fill ? d_readdata[23:16] : sn2_v ? sn2_d : acc_data[23:16];

// ---------------------------------------------------------------- the machine
always @(posedge clk) begin
    if (!rst_n) begin
        state <= S_IDLE;
        m_readdatavalid <= 1'b0; i_readdatavalid <= 1'b0;
        wr_burst <= 1'b0; acc_v <= 1'b0; acc_age <= 3'd0; wq_v <= 1'b0; wq2_v <= 1'b0; sn2_v <= 1'b0; rb_v <= 4'd0; latch <= 32'd0;
        pf_busy <= 1'b0; pf_req <= 1'b0; pf_kill <= 1'b0; lr_v <= 1'b0; lr_seq <= 1'b0;
        slot_base0 <= 3'd0; slot_base1 <= 3'd0; f_idx <= 11'd0; f_busy <= 1'b0;

        seq_idx <= 3'd0; seq_async_n <= 1'b1; seq_sync_n <= 1'b1; seq_8dot <= 1'b1; seq_dotdiv <= 1'b0;
        seq_scroff <= 1'b0; seq_mapmask <= 4'hF;
        seq_cmap_a <= 3'd0; seq_cmap_b <= 3'd0; seq_256k <= 1'b1; seq_oedis <= 1'b1; seq_chain4 <= 1'b1;

        crtc_idx <= 5'd0;
        crtc_htotal <= 8'd95; crtc_hde <= 8'd79; crtc_hbs <= 8'd80; crtc_hbe <= 6'd34; crtc_hrs <= 8'd84;
        crtc_hskew <= 2'd0; crtc_hre <= 5'd0;
        crtc_vtotal <= 10'd447; crtc_vrs <= 10'd412; crtc_vre <= 4'd14; crtc_vde <= 10'd399;
        crtc_vbs <= 10'd406; crtc_vbe <= 8'd185; crtc_lcmp <= 10'd1023;
        crtc_dscan <= 1'b0; crtc_preset <= 5'd0; crtc_rowmax <= 5'd1; crtc_uline <= 5'd0;
        crtc_curoff <= 1'b0; crtc_curstart <= 5'd0; crtc_curend <= 5'd0; crtc_curskew <= 2'd0;
        crtc_start <= 16'd0; crtc_bpan <= 2'd0; crtc_offset <= 8'd40; crtc_curaddr <= 16'd0;
        crtc_dword <= 1'b1; crtc_byte <= 1'b0; crtc_bit0 <= 1'b1; crtc_bit13 <= 1'b1; crtc_bit14 <= 1'b1;
        crtc_syncen <= 1'b1; crtc_protect <= 1'b1;

        gc_idx <= 4'd0; gc_setmap <= 4'd0; gc_enmap <= 4'd0; gc_cmpmap <= 4'd0; gc_dontcare <= 4'hF;
        gc_func <= 2'd0; gc_rot <= 3'd0; gc_rmap <= 2'd0; gc_shift <= 2'd2;
        gc_rmode <= 1'b0; gc_wmode <= 2'd0; gc_sysmem <= 2'd1; gc_bitmask <= 8'hFF;

        at_idx <= 5'd0; at_ff <= 1'b0; at_venable <= 1'b1; at_8bit <= 1'b1; at_b54en <= 1'b0;
        at_panlc <= 1'b0; at_blink <= 1'b0; at_9same <= 1'b0; at_gfx <= 1'b1;
        at_overscan <= 8'd0; at_mask <= 4'hF; at_pan <= 4'd0; at_b76 <= 2'd0; at_b54 <= 2'd0;

        misc_vpol <= 1'b0; misc_hpol <= 1'b1; misc_oepage <= 1'b1; misc_clksel <= 2'd0;
        misc_enram <= 1'b1; misc_color <= 1'b1;

        dac_mask <= 8'hFF; dac_isread <= 1'b0; dac_wbuf <= 12'd0; dac_widx <= 8'd0; dac_ridx <= 8'd0;
        dac_cnt <= 2'd0;
    end else begin
        m_readdatavalid <= 1'b0;
        i_readdatavalid <= 1'b0;

        case (state)
        // ------------------------------------------------------------ take a command
        S_IDLE: begin
            if (take_m) begin
                cur_read  <= m_read;
                cur_be    <= m_byteenable;
                lanes     <= m_byteenable;
                cur_wdata <= m_writedata;
                if (m_read) begin
                    cur_word <= m_address[16:2];
                    rd_left  <= (m_burstcount == 3'd0) ? 3'd1 : m_burstcount;
                end else begin
                    cur_word <= wr_burst ? cur_word + 15'd1 : m_address[16:2];    // (burst: the next dword)
                    if (!wr_burst && m_burstcount > 3'd1) begin
                        wr_burst <= 1'b1;
                        wr_left  <= m_burstcount - 3'd1;
                    end else if (wr_burst) begin
                        wr_left  <= wr_left - 3'd1;
                        if (wr_left == 3'd1) wr_burst <= 1'b0;
                    end
                end
                state <= S_MLANE;
            end else if (acc_flush) begin
                emit_ret <= S_IDLE; state <= S_EMIT;
            end else if (take_i) begin
                cur_read  <= i_read;
                cur_word  <= { 1'b0, i_address[15:2] };
                lanes     <= i_byteenable;
                cur_wdata <= i_writedata;
                state     <= S_IOA;
            end else if ((f_busy || need0 || need1) && !pf_busy && !acc_v && !sn2_v) begin
                // font slot reload, one DDR line at a time (a started reload runs to its end)
                if (!f_busy) begin
                    f_busy <= 1'b1;
                    f_slot <= !need0;
                    f_base <= need0 ? base_a : base_b;
                end
                beat  <= 2'd0;
                state <= S_FREQ;
            end
        end

        // ------------------------------------------------------------ memory: byte lanes (writes: a lane group per clock)
        S_MLANE: begin
            if (lanes == 4'd0) begin
                if (cur_read) state <= S_MRESP;
                else state <= S_IDLE;
            end else if (!cur_read) begin
                // (a write command's last lane done: straight to S_IDLE, the merge buffer stays open)
                if (oob || wbe == 4'd0) begin
                    lanes <= lanes_rest;
                    if (lanes_rest == 4'd0) state <= S_IDLE;
                end
                else if (lane_w) begin            // (else: waiting to hand the merge buffer over)
                    acc_be   <= (acc_v && !hand_now ? acc_be : 4'd0) | wbe;
                    if (rc_hit) rb_v[vs] <= 1'b0;
                    if (pf_hitw) pf_kill <= 1'b1;
                    lr_seq <= 1'b0;
                    acc_addr <= vaddr;
                    acc_v    <= 1'b1;
                    lanes    <= lanes_rest;
                    if (lanes_rest == 4'd0) state <= S_IDLE;
                end
            end else begin
                if (acc_v) begin                    // (written data first: the merge buffer to the posted write)
                    emit_ret <= S_MLANE; state <= S_EMIT;
                end else if (oob) lanes[lane] <= 1'b0;
                else if (rc_hit) state <= S_RD2;   // the cache word comes out next clock
                else if (!pf_busy) begin            // (a prefetch out: wait - it may be this line)
                    rd_line <= vline; rb_line[vs] <= vline; rb_v[vs] <= 1'b0;
                    beat <= 2'd0;
                    state <= S_RDREQ;
                end
            end
        end

        S_EMIT: if (hand_ok) begin
            acc_v <= 1'b0;
            state <= emit_ret;
        end

        S_RD2: begin
            latch <= rword;
            lr_v <= 1'b1; lr_line <= vline;
            lr_seq <= lr_v && (vline == lr_line || vline == lr_line + 14'd1);
            lanes[lane] <= 1'b0;
            state <= S_MLANE;
        end

        S_RDREQ: if (!d_waitrequest && m_rd_ok) state <= S_RDWAIT;
        S_RDWAIT: if (d_readdatavalid) begin
            beat <= beat + 2'd1;
            if (beat == 2'd3) begin rb_v[rd_line[1:0]] <= 1'b1; state <= S_MLANE; end
        end

        S_MRESP: begin
            m_readdatavalid <= 1'b1;
            if (rd_left > 3'd1) begin
                rd_left  <= rd_left - 3'd1;
                cur_word <= cur_word + 15'd1;
                lanes    <= cur_be;
                state    <= S_MLANE;
            end else state <= S_IDLE;
        end

        // ------------------------------------------------------------ I/O: one port per two cycles
        S_IOA: begin
            if (lanes == 4'd0) state <= cur_read ? S_IORESP : S_IDLE;
            else state <= S_IOB;                // (dac_qa is valid for dac_ridx in the next cycle)
        end
        S_IOB: begin
            lanes[lane] <= 1'b0;
            state <= S_IOA;
            if (cur_read) begin
                if (!ignored) begin
                    if (crtc_blk && pa == 4'hA) at_ff <= 1'b0;
                    if (blk_c && pa == 4'h9) begin
                        if (dac_cnt == 2'd2) begin dac_cnt <= 2'd0; dac_ridx <= dac_ridx + 8'd1; end
                        else dac_cnt <= dac_cnt + 2'd1;
                    end
                end
            end else if (!ignored) begin
                if (blk_c) case (pa)
                4'h0: begin
                    at_ff <= !at_ff;
                    if (!at_ff) begin at_idx <= lbyte[4:0]; at_venable <= lbyte[5]; end
                    else if (at_idx < 5'h10) at_palr[at_idx[3:0]] <= lbyte[5:0];
                    else case (at_idx)
                        5'h10: begin at_b54en <= lbyte[7]; at_8bit <= lbyte[6]; at_panlc <= lbyte[5];
                                     at_blink <= lbyte[3]; at_9same <= lbyte[2]; at_gfx <= lbyte[0]; end
                        5'h11: at_overscan <= lbyte;
                        5'h12: at_mask <= lbyte[3:0];
                        5'h13: at_pan <= lbyte[3:0];
                        5'h14: begin at_b76 <= lbyte[3:2]; at_b54 <= lbyte[1:0]; end
                        default: ;
                    endcase
                end
                4'h2: begin misc_vpol <= lbyte[7]; misc_hpol <= lbyte[6]; misc_oepage <= lbyte[5];
                            misc_clksel <= lbyte[3:2]; misc_enram <= lbyte[1]; misc_color <= lbyte[0]; end
                4'h4: seq_idx <= lbyte[2:0];
                4'h5: case (seq_idx)
                    3'd0: begin seq_async_n <= lbyte[0]; seq_sync_n <= lbyte[1]; end
                    3'd1: begin seq_8dot <= lbyte[0]; seq_dotdiv <= lbyte[3]; seq_scroff <= lbyte[5]; end
                    3'd2: seq_mapmask <= lbyte[3:0];
                    3'd3: begin seq_cmap_a <= { lbyte[5], lbyte[3:2] }; seq_cmap_b <= { lbyte[4], lbyte[1:0] }; end
                    3'd4: begin seq_256k <= lbyte[1]; seq_oedis <= lbyte[2]; seq_chain4 <= lbyte[3]; end
                    default: ;
                endcase
                4'h6: dac_mask <= lbyte;
                4'h7: begin dac_ridx <= lbyte; dac_isread <= 1'b1; dac_cnt <= 2'd0; end
                4'h8: begin dac_widx <= lbyte; dac_isread <= 1'b0; dac_cnt <= 2'd0; end
                4'h9: begin
                    dac_wbuf <= { dac_wbuf[5:0], lbyte[5:0] };
                    if (dac_cnt == 2'd2) begin dac_cnt <= 2'd0; dac_widx <= dac_widx + 8'd1; end   // (dac_we)
                    else dac_cnt <= dac_cnt + 2'd1;
                end
                4'hE: gc_idx <= lbyte[3:0];
                4'hF: case (gc_idx)
                    4'd0: gc_setmap <= lbyte[3:0];
                    4'd1: gc_enmap <= lbyte[3:0];
                    4'd2: gc_cmpmap <= lbyte[3:0];
                    4'd3: begin gc_func <= lbyte[4:3]; gc_rot <= lbyte[2:0]; end
                    4'd4: gc_rmap <= lbyte[1:0];
                    4'd5: begin gc_shift <= lbyte[6:5]; gc_rmode <= lbyte[3]; gc_wmode <= lbyte[1:0]; end
                    4'd6: gc_sysmem <= lbyte[3:2];
                    4'd7: gc_dontcare <= lbyte[3:0];
                    4'd8: gc_bitmask <= lbyte;
                    default: ;
                endcase
                default: ;
                endcase else if (pa == 4'h4) crtc_idx <= lbyte[4:0];
                else if (pa == 4'h5) begin
                    // line compare bit 8 (in register 7) is not write protected
                    if (crtc_idx == 5'h07) crtc_lcmp[8] <= lbyte[4];
                    if (!crtc_protect || crtc_idx >= 5'd8) case (crtc_idx)
                    5'h00: crtc_htotal <= lbyte;
                    5'h01: crtc_hde <= lbyte;
                    5'h02: crtc_hbs <= lbyte;
                    5'h03: crtc_hbe[4:0] <= lbyte[4:0];
                    5'h04: crtc_hrs <= lbyte;
                    5'h05: begin crtc_hbe[5] <= lbyte[7]; crtc_hskew <= lbyte[6:5]; crtc_hre <= lbyte[4:0]; end
                    5'h06: crtc_vtotal[7:0] <= lbyte;
                    5'h07: begin
                        crtc_vtotal[8] <= lbyte[0]; crtc_vde[8] <= lbyte[1]; crtc_vrs[8] <= lbyte[2];
                        crtc_vbs[8] <= lbyte[3]; crtc_vtotal[9] <= lbyte[5]; crtc_vde[9] <= lbyte[6]; crtc_vrs[9] <= lbyte[7];
                    end
                    5'h08: begin crtc_bpan <= lbyte[6:5]; crtc_preset <= lbyte[4:0]; end
                    5'h09: begin crtc_dscan <= lbyte[7]; crtc_lcmp[9] <= lbyte[6]; crtc_vbs[9] <= lbyte[5]; crtc_rowmax <= lbyte[4:0]; end
                    5'h0A: begin crtc_curoff <= lbyte[5]; crtc_curstart <= lbyte[4:0]; end
                    5'h0B: begin crtc_curskew <= lbyte[6:5]; crtc_curend <= lbyte[4:0]; end
                    5'h0C: crtc_start[15:8] <= lbyte;
                    5'h0D: crtc_start[7:0] <= lbyte;
                    5'h0E: crtc_curaddr[15:8] <= lbyte;
                    5'h0F: crtc_curaddr[7:0] <= lbyte;
                    5'h10: crtc_vrs[7:0] <= lbyte;
                    5'h11: begin crtc_protect <= lbyte[7]; crtc_vre <= lbyte[3:0]; end
                    5'h12: crtc_vde[7:0] <= lbyte;
                    5'h13: crtc_offset <= lbyte;
                    5'h14: begin crtc_dword <= lbyte[6]; crtc_uline <= lbyte[4:0]; end
                    5'h15: crtc_vbs[7:0] <= lbyte;
                    5'h16: crtc_vbe <= lbyte;
                    5'h17: begin crtc_syncen <= lbyte[7]; crtc_byte <= lbyte[6]; crtc_bit0 <= lbyte[5];
                                 crtc_bit14 <= lbyte[1]; crtc_bit13 <= lbyte[0]; end
                    5'h18: crtc_lcmp[7:0] <= lbyte;
                    default: ;
                    endcase
                end
            end
        end
        S_IORESP: begin
            i_readdatavalid <= 1'b1;
            state           <= S_IDLE;
        end

        // ------------------------------------------------------------ font slot reload: plane 2 of one line
        S_FREQ: if (!d_waitrequest && m_rd_ok) state <= S_FWAIT;
        S_FWAIT: if (d_readdatavalid) begin
            beat    <= beat + 2'd1;
            if (beat == 2'd3) begin
                f_idx <= f_idx + 11'd1;
                if (f_idx == 11'h7FF) begin
                    f_busy <= 1'b0;
                    if (f_slot) slot_base1 <= f_base; else slot_base0 <= f_base;
                end
                state <= S_IDLE;
            end
        end
        default: state <= S_IDLE;
        endcase

        // ------------------------------------------------------------ posted write, merge buffer age
        if (hand) begin
            if (!wq_v || wq_take) begin         // (with wq2 empty: into the head)
                wq_v <= 1'b1; wq_addr <= acc_addr; wq_data <= acc_data; wq_be <= acc_be;
            end else begin
                wq2_v <= 1'b1; wq2_addr <= acc_addr; wq2_data <= acc_data; wq2_be <= acc_be;
            end
        end else if (wq_take) begin
            if (wq2_v) begin
                wq_addr <= wq2_addr; wq_data <= wq2_data; wq_be <= wq2_be; wq2_v <= 1'b0;
            end else wq_v <= 1'b0;
        end
        // font snoop (plane 2 into the map a slot holds or is being reloaded with): the first slot at the hand-over,
        // the second (both slots follow the map) the next clock
        sn2_v <= hand && snoop0 && snoop1;
        sn2_a <= acc_addr[12:0]; sn2_d <= acc_data[23:16];
        if (lane_w || !acc_v) acc_age <= 3'd0;
        else if (state == S_IDLE && acc_age != 3'd7) acc_age <= acc_age + 3'd1;

        // ------------------------------------------------------------ prefetcher
        if (!pf_busy) begin
            if (lr_v && lr_seq && !(ph1 && ph2) && state == S_IDLE && !take_m && !take_i && !f_busy && !need0 && !need1 &&
                !acc_v && !wq_v) begin
                pf_busy <= 1'b1; pf_req <= 1'b1; pf_kill <= 1'b0; pf_beat <= 2'd0;
                pf_line <= pw; rb_line[pw[1:0]] <= pw; rb_v[pw[1:0]] <= 1'b0;
            end
        end else begin
            if (pf_req && !d_waitrequest) pf_req <= 1'b0;
            if (pf_fill) begin
                pf_beat <= pf_beat + 2'd1;
                if (pf_beat == 2'd3) begin
                    pf_busy <= 1'b0;
                    rb_v[pf_line[1:0]] <= !(pf_kill || pf_hitw);
                end
            end
        end
    end
end

endmodule
