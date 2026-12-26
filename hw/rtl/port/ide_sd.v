// IDE (ATA) hard disk on an SD card (ours; replaces ao486's hdd + driver_sd). docs/IDE_SD.md.
//
// The ATA side keeps hdd.v's ports and register behaviour (I/O 1F0h-1F7h as two dwords, 3F6h, IRQ 14, the
// boot_config `mgmt` registers), so the BIOS, DOS and Windows' ESDI_506 see the same drive. The data path is new:
// a 32-sector ring buffer (block RAM) between the CPU's PIO and sd_host's streams.
//
// Reads: a CMD18 stream opens at the command's LBA; DRQ goes up for each DRQ block (1 sector, or the multiple
// count) as soon as its sectors are in the ring, and the stream keeps reading ahead (up to 32 sectors past the
// oldest unread one, never past the end of the disk) after the command. A read that starts inside what the stream
// has (or is about to deliver) uses it; anything else stops the stream and opens a new one.
// Writes: any read stream is stopped and the ring emptied; the CPU fills sectors, a CMD25 stream sends them while
// the CPU fills the next DRQ block; CMD12 at the end of the command, then the completion interrupt.
//
// mgmt (boot_config device 3): 0 IDENTIFY dwords (128 writes, in order), 1 cylinders, 2 heads, 3 sectors per
// track, 4 sectors per cylinder, 5 total sectors, 6 SD block of LBA 0, 7 SD clock: half period - 1 in system
// clocks (default 0 = 25 MHz, with fallback; 1 = 12.5 MHz). Above 50 MHz (CLK_HZ) sd_host stretches the high half
// of the fastest clock by one system clock (0: clk / 3, 20 MHz at 60, 25 at 75; 1: clk / 5), above 75 MHz both halves
// (0: clk / 4, 20 MHz at 80; 1: clk / 6): SD default speed is 25 MHz at most.
// The BIOS's port (8890h / 8894h, docs/IDE_SD.md "Disk size port"): the same mgmt writes from the CPU, and the card's
// size. Write 8890h: bits 2-0 the mgmt address for 8894h, bit 7 = 1 locks the port until reset. Write 8894h: a mgmt
// write (ignored once locked). Read (either): { csd_ok, card_ccs, locked, csd[28:0] } (sd_host: CSD bits 81:80, 73:47).
// The IDENTIFY pointer wraps at 128 dwords, so a full table from the BIOS starts at word 0 like boot_config's.
//
// CD-ROM drive (docs/IDE_SD.md "CD-ROM drive"): an ATAPI device as the primary channel's slave (device bit 1), on when
// the BIOS turns it on (else the slave is absent, as before). Its discs are ISO images on the card, each a list of
// extents { first image block (512-byte units), first card block } in the extent RAM (32 per disc slot, shared), named in
// the disc table (32 dwords per disc: 0-15 the name, 16 { flags, extent count, first extent }, 17 size in 2048-byte
// sectors, 18 the lead-out as MSF; flags bit 0 too fragmented, bit 1 the name was cut at 64 characters). It shares the task file writes, the ring buffer and the SD stream with the disk:
// a READ finds its extent by a binary search and streams on through the ring, closing and reopening the SD stream at
// each extent's end. Every other reply comes from a reply ROM with a few fields patched in.
// The BIOS's CD port (8898h / 889Ch, dword accesses): write 8898h { bit 31 lock until reset, bits 17-16 region (0
// extents, 1 disc table, 2 control), bits 15-0 a dword pointer }; 889Ch reads / writes the region at the pointer and
// moves it on (extents: two dwords each, the image block then the card block; the second writes the entry). Control
// (region 2, writes): bit 0 the drive on, bit 1 load disc bits 15-8 (from the table), bit 2 no disc, bit 3 the tables
// are complete (for the disc menu; any later extent / table write clears it). Writes are ignored once locked. Read
// 8898h: { locked, on, disc present, medium changed, tables complete, tracks, 0, loading, disc (FFh none), extent
// index bits, CD_DISCS }.
// CD_AUDIO (docs/CDROM_AUDIO.md): region 3 = the track pool (four dwords per track, the fourth writes the entry), disc
// table dwords 19-21 (tracks, image blocks, lead-out LBA), READ TOC from the pool, raw 2352-byte data sectors; the
// status bit "tracks" says the drive has it. Without it the drive ignores dwords 19-21 and region 3 (as before).
// FLOPPY (docs/FLOPPY.md): drive A:'s images. The disc table gets a second half (32 more slots of 32 dwords, region 1 from
// CD_DISCS * 32 on): the BIOS keeps the floppy images' names, sizes, geometry and extents there. The hardware itself knows
// only which image is in the drive, "changed", and how to move one 512-byte card block between the card and a sector
// buffer; the BIOS (INT 13h, bios/sys/floppy.S) works out the card block. Pointer bit 18 selects:
//   region 4  the sector buffer, dwords 0-127, read and write (locked or not)
//   region 5  write: dword 0 the card block; dword 1 the command { bits 15-8 a slot, bit 4 insert that slot, bit 3 take
//             the disk out (both only until the lock), bit 2 clear "changed", bit 1 write the buffer to the card block,
//             bit 0 read it }. Read (any dword): { busy, error, changed, a disk in, 4'd0, slot (FFh none), 16'h4644 }
// Status bit 25 of 8898h says the drive has it. A block is one turn of the CD audio's card sharing (au): the disk's or the
// CD's stream is parked, closed, and reopened where it stopped; the audio's own turns come first.
// The disc menu (cd_menu.v, docs/IDE_SD.md "The disc menu") reads the disc table through a second port and changes
// the disc as the BIOS's control register does (eject, then load from the table): with the port locked too.
module ide_sd #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter integer CD_DISCS  = 32,           // disc slots (32 / 64 / 128); 32 extents each
    parameter integer AU_HZ     = 44100,        // CD audio sample rate (tests: faster)
    parameter [24:0] SD_TO_RD   = CLK_HZ / 4,   // 250 ms
    parameter [25:0] SD_TO_BUSY = CLK_HZ / 2    // 500 ms
)(
    input               clk,
    input               rst_n,

    output              irq,

    input               io_address,
    input       [3:0]   io_byteenable,
    input               io_read,
    output reg  [31:0]  io_readdata,
    input               io_write,
    input       [31:0]  io_writedata,

    input               ide_3f6_read,
    output reg  [7:0]   ide_3f6_readdata,
    input               ide_3f6_write,
    input       [7:0]   ide_3f6_writedata,

    input       [2:0]   mgmt_address,
    input               mgmt_write,
    input       [31:0]  mgmt_writedata,

    input               cp_write,               // the BIOS's port: a write to 8890h (cp_a2 = 0) / 8894h (1)
    input               cp_read,                // a read of 8890h / 8894h (cp_rd the clock after)
    input               cp_a2,
    input               cp_a3,                  // 0: the disk size port (8890h / 8894h), 1: the CD port (8898h / 889Ch)
    input       [31:0]  cp_wd,
    output      [31:0]  cp_rd,                  // all ones but the clock after cp_read

    input       [12:0]  mn_ta,                  // the disc menu (cd_menu.v): the disc table's second read port
    output reg  [31:0]  mn_tq,                  // ... the clock after
    input               mn_ld,                  // ... eject, then load disc mn_idx unless mn_none (any time, locked or not)
    input               mn_none,
    input       [7:0]   mn_idx,
    output              mn_ok,                  // ... the drive is on and the BIOS has given it the whole table
    output              mn_present,             // ... the disc in the drive
    output      [7:0]   mn_cur,
    input               mn_fd,                  // (FLOPPY) mn_ld is for the floppy drive
    output              mf_ok,                  // ... the table is complete (whether or not the CD-ROM drive is on)
    output              mf_present,             // ... the image in the floppy drive
    output      [7:0]   mf_cur,

    // the floppy controller (fdc.v, define FDC): card blocks and the sector buffer, and the disc table through mn_ta
    output reg          fx_ins,                 // another disk in drive A:, or none (a pulse)
    input               fx_go, fx_dir,          // move a block (a pulse; 1: to the card)
    input       [31:0]  fx_lba,
    output reg          fx_done, fx_err,
    input               fx_use, fx_we,          // the buffer's port
    input       [6:0]   fx_a,
    input       [31:0]  fx_wd,
    output      [31:0]  fx_q,

    output      [15:0]  stat_retries,
    output              stat_slow,              // the SD clock fell back to 12.5 MHz
    output reg  [15:0]  cd_l,                   // CD audio (CD_AUDIO): signed 16-bit, held between 44.1 kHz ticks
    output reg  [15:0]  cd_r,

    output              sd_clk,
    inout               sd_cmd,
    inout       [3:0]   sd_dat
);

// ---------------------------------------------------------------- I/O decode
reg io_read_last;
always @(posedge clk) io_read_last <= !rst_n ? 1'b0 : io_read_last ? 1'b0 : io_read;
wire io_rv = io_read && !io_read_last;                       // first cycle of a read

wire wr_feat = io_write && !io_address && io_byteenable[1:0] == 2'b10;
wire wr_cnt  = io_write && !io_address && io_byteenable[2:0] == 3'b100;
wire wr_sec  = io_write && !io_address && io_byteenable == 4'b1000;
wire wr_cyl0 = io_write &&  io_address && io_byteenable[0];
wire wr_cyl1 = io_write &&  io_address && io_byteenable[1:0] == 2'b10;
wire wr_dh   = io_write &&  io_address && io_byteenable[2:0] == 3'b100;
wire wr_cmd  = io_write &&  io_address && io_byteenable == 4'b1000;
wire rd_stat = io_rv    &&  io_address && io_byteenable == 4'b1000;
wire [2:0] dsz = io_byteenable == 4'b1111 ? 3'd4 : io_byteenable[1:0] == 2'b11 ? 3'd2 : io_byteenable[0] ? 3'd1 : 3'd0;

// ---------------------------------------------------------------- mgmt
reg [16:0] m_cyls;
reg [4:0]  m_heads;
reg [8:0]  m_spt;
reg [13:0] m_spc;
reg [31:0] m_sectors;
reg [6:0]  id_wp;
reg [31:0] idram [0:127];
// the BIOS's port: boot_config's writes come before the CPU runs, so the two never meet
reg        cp_lock, cp_rq, cp_rq2, cp_rq3;
reg [2:0]  cp_addr;
wire       csd_ok, card_ccs;
wire [28:0] csd;
wire [31:0] cd_prd;                                           // the CD port's read data (below)
always @(posedge clk) begin
    cp_rq <= cp_read; cp_rq2 <= cp_a2; cp_rq3 <= cp_a3;
    if (!rst_n) begin cp_lock <= 1'b0; cp_addr <= 3'd0; end
    else if (cp_write && !cp_a2 && !cp_a3) begin cp_addr <= cp_wd[2:0]; if (cp_wd[7]) cp_lock <= 1'b1; end
end
assign cp_rd = !cp_rq ? 32'hFFFFFFFF : cp_rq3 ? cd_prd : { csd_ok, card_ccs, cp_lock, csd };
wire        mw = mgmt_write || (cp_write && cp_a2 && !cp_a3 && !cp_lock);
wire [2:0]  ma = mgmt_write ? mgmt_address : cp_addr;
wire [31:0] md = mgmt_write ? mgmt_writedata : cp_wd;
always @(posedge clk) begin
    if (!rst_n) begin
        m_cyls <= 17'd0; m_heads <= 5'd0; m_spt <= 9'd0; m_spc <= 14'd0; m_sectors <= 32'd0; id_wp <= 7'd0;                  // (25 MHz; sd_slow below)
    end else if (mw) case (ma)
        3'd0: begin idram[id_wp] <= md; id_wp <= id_wp + 7'd1; end
        3'd1: m_cyls    <= md[16:0];
        3'd2: m_heads   <= md[4:0];
        3'd3: m_spt     <= md[8:0];
        3'd4: m_spc     <= md[13:0];
        3'd5: m_sectors <= md;
        default: ;                                      // (6, 7: the disk's first block and the SD clock's divider until 26 Dec 2026)
    endcase
end

// ---------------------------------------------------------------- SD side
// 25 MHz falls back to 12.5 MHz for good (until the next reset) after 2 repeated blocks
// (CRC / timeout): a block's last tries (of 4) already run slow, so a card or wiring that does not take 25 MHz costs a
// few retries, not an error
reg         sd_slow;
always @(posedge clk) if (!rst_n) sd_slow <= 1'b0; else if (stat_retries >= 16'd2) sd_slow <= 1'b1;
assign      stat_slow = sd_slow;
wire        sd_ready, card_ok, init_done, sd_rd_open, sd_wr_open, sd_parked;
wire        rd_we, rd_done, rd_ok, wr_done, wr_ok;
wire [6:0]  rd_wa, wr_ra;
wire [31:0] rd_wd;
reg  [31:0] b_rd;
reg         req_init, req_rd, req_wr, req_stop;
reg  [31:0] req_lba;
wire [31:0] rd_limit;
wire        wr_avail;
wire [31:0] wr_rd;
sd_host #(.TO_RD(SD_TO_RD), .TO_BUSY(SD_TO_BUSY), .HALF_INIT(CLK_HZ / 781250 - 1), .CLK3(CLK_HZ > 50_000_000), .CLK4(CLK_HZ > 75_000_000)) sd (
    .clk(clk), .rst_n(rst_n), .run_half({ 7'd0, sd_slow }),
    .req_init(req_init), .req_rd(req_rd), .req_wr(req_wr), .req_stop(req_stop), .req_lba(req_lba),
    .ready(sd_ready), .card_ok(card_ok), .init_done(init_done), .rd_open(sd_rd_open), .wr_open(sd_wr_open), .rd_parked(sd_parked),
    .rd_limit(rd_limit), .rd_we(rd_we), .rd_wa(rd_wa), .rd_wd(rd_wd), .rd_done(rd_done), .rd_ok(rd_ok),
    .wr_avail(wr_avail), .wr_ra(wr_ra), .wr_rd(wr_rd), .wr_done(wr_done), .wr_ok(wr_ok),
    .stat_retries(stat_retries), .csd_ok(csd_ok), .csd(csd), .card_ccs(card_ccs),
    .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
);
reg init_seen;                                                // the card's first init has finished
always @(posedge clk) init_seen <= !rst_n ? 1'b0 : init_seen | init_done;

// ---------------------------------------------------------------- floppy drive (FLOPPY)
`ifdef FLOPPY
localparam FDA = 1'b1;
`else
localparam FDA = 1'b0;
`endif
reg         fd_pend, fd_dir;                                  // a block to move: waiting or under way; 1 = to the card
reg         fd_own;                                           // this turn of the card is the floppy's
reg         fd_rd, fd_wr;                                     // ... its read stream is open / its block is to be written
reg         fx_rq, fx_on;                                     // a block of the floppy controller's: waiting / under way
reg         fd_err, f_chg, f_pres;
reg  [4:0]  f_idx;
reg  [31:0] fd_blk, fd_lim;
reg  [31:0] fbuf [0:127];                                     // the sector buffer (one user at a time: the CPU, or the card)
reg  [31:0] fb_q;

// ---------------------------------------------------------------- CD audio (CD_AUDIO; docs/CDROM_AUDIO.md 5.2 - 5.3)
// The reader turns the play range into a stream of 32-bit stereo samples in a 16 KB FIFO: audio track sectors from the
// card (its own extent cursor, up to 8 blocks a turn), gaps as silence. It takes the card between the data streams'
// blocks: the stream open then is parked (rd_limit 0) or idled (wr_avail 0), closed, and reopened where it stopped
// after the audio's blocks. The output takes a sample per AU_HZ tick and counts the position in sectors of 588.
localparam [4:0] AU_IDLE = 5'd0, AU_SEG = 5'd1, AU_HOLD = 5'd2, AU_STOPW = 5'd3, AU_X0 = 5'd4, AU_X1 = 5'd5,
                 AU_X2 = 5'd6, AU_X3 = 5'd7, AU_X4 = 5'd8, AU_OPEN = 5'd9, AU_RUN = 5'd10, AU_ASTOP = 5'd11,
                 AU_REST = 5'd12, AU_N0 = 5'd13, AU_N1 = 5'd14, AU_N2 = 5'd15, AU_N3 = 5'd16, AU_XW = 5'd17,
                 AU_N4 = 5'd18, AU_F0 = 5'd19, AU_F1 = 5'd20, AU_F2 = 5'd21;
reg  [4:0]  au;
reg         au_own;                                           // the audio has the card (the others wait)
reg         au_rd;                                            // ... its read stream is open (rd_we / rd_done are its)
reg  [1:0]  au_kind;                                          // the stream it closed: 0 none, 1 CD, 2 disk read, 3 write
reg  [2:0]  a_st;                                             // 0 no status (15h), 1 playing, 2 paused, 3 done, 4 error
reg  [18:0] a_pos;                                            // the output's sector (LBA)
reg  [9:0]  a_sc;                                             // ... samples of it out (0-587)
reg  [18:0] r_lba, r_end;                                     // the reader: next sector, the play's end (exclusive)
reg         r_done;                                           // ... all of the play is in the FIFO
reg  [PB-1:0] a_pi;                                           // ... its track (pool entry, index in the disc)
reg  [6:0]  a_ti;
reg  [31:0] a_need, a_lim;                                    // ... the segment: image bytes still to come, its end
reg  [18:0] g_sec;                                            // ... a gap: silent samples still to come: g_sec x 588
reg  [9:0]  g_smp;                                            //     + g_smp (no multiplier: 90 MHz)
wire        g_z = g_sec == 19'd0 && g_smp == 10'd0;
reg  [18:0] n_r0, n_r1;                                       // ... the segment's sectors from its track's start
reg  [18:0] n_st;                                             // ... its track's start (sys100 C1)
reg  [27:0] n_img;
reg  [11:0] ae_idx;                                           // the audio's extent: index, first image block, end, card
reg  [22:0] ae_img0, ae_end;
reg  [31:0] ae_card0;
reg         ae_v;
reg  [22:0] au_tl, au_bend;                                   // the audio stream: image block arriving, the turn's end
reg  [31:0] au_lim;
reg         au_pok;                                           // the pool read was the audio's
reg  [31:0] wr_n;                                             // write stream: blocks written since it opened
reg  [15:0] u_cnt;                                            // underruns
reg         u_hold;                                           // the output waits for 8 blocks (start, underrun)
// FIFO: 4096 samples (16 KB)
reg  [31:0] fram [0:4095];
reg  [12:0] f_wp, f_rp;
wire [12:0] f_lvl = f_wp - f_rp;
reg  [31:0] f_q;
reg         f_nz;                                             // f_lvl was not 0 a clock ago (f_q is good)
wire [22:0] au_b    = a_need[31:9];                           // the block the reader needs
wire [31:0] wa_img  = { au_tl, rd_wa, 2'b00 };                // the image byte of the word arriving
// (sys100 G) sd_parked a clock late: parked stays parked while rd_limit stands still - the audio's / the floppy's own stream
// (its limit is set when it opens), and AU_HOLD from two clocks after au_own (rd_limit_q is 0 by then)
reg         sdp_q, own_q, own_q2;
always @(posedge clk) begin sdp_q <= sd_parked; own_q <= rst_n && au_own; own_q2 <= own_q && au_own; end
reg         g_zq;                                             // g_z a clock late (used with sg_v: right from AU_SEG's second clock)
always @(posedge clk) g_zq <= g_z;
reg         sg_lt, sg_v;                                       // (sys100 C1) a_need < a_lim registered / good in AU_SEG
wire        fw_sd   = au_rd && rd_we && wa_img == a_need && sg_lt;   // (words are many clocks apart: sg_lt has settled)
wire        pl_take;                                          // a PLAY takes over the reader (assigned below)
wire        fw_gap  = au == AU_SEG && !g_z && f_lvl[12] == 1'b0 && !pl_take;
wire        f_we    = fw_sd || fw_gap;
always @(posedge clk) begin
    if (f_we) fram[f_wp[11:0]] <= fw_sd ? rd_wd : 32'd0;
    f_q <= fram[f_rp[11:0]];
end
// (sys100 P9) the turn's first block and end, and their card blocks, in two steps (a_need -> + 8 -> two compares -> two adds
// was 20 levels). The reader's block and the extent stand still from AU_X0 on: right when AU_OPEN uses them.
reg  [22:0] au_bq, au_beq;
reg  [31:0] au_cb, au_cl;
wire        seg_sd  = g_zq && sg_v && sg_lt;       // the segment needs the card
// (a_need / a_lim stand still in AU_SEG but for a PLAY's start: AU_SEG's first clock, and the one after a PLAY, wait)
always @(posedge clk) begin sg_lt <= a_need < a_lim; sg_v <= rst_n && au == AU_SEG && !pl_take; end
// synthesis translate_off
always @(posedge clk) if (rst_n && req_stop && sd_rd_open && au_own && !sd_parked) $display("[ide] ERROR %0t stop of a running stream", $time);
always @(posedge clk) if (rst_n && au == AU_SEG && sg_v && g_zq && !g_z) $display("[ide] ERROR %0t audio gap check", $time);
always @(posedge clk) if (rst_n && ((au == AU_SEG && sg_v) || (au_rd && rd_we)) && sg_lt !== (a_need < a_lim))
    $display("[ide] ERROR %0t audio segment check", $time);
// synthesis translate_on
// the turn's blocks: 8, to the extent's end, to the segment's end
wire [22:0] lim_blk = a_lim[31:9] + { 22'd0, a_lim[8:0] != 9'd0 };
wire [22:0] b8      = au_b + 23'd8;
wire [22:0] au_be   = (b8 < ae_end && b8 < lim_blk) ? b8 : (ae_end < lim_blk) ? ae_end : lim_blk;
always @(posedge clk) begin
    au_bq <= au_b; au_beq <= au_be;
    au_cb <= ae_card0 + { 9'd0, au_bq - ae_img0 }; au_cl <= ae_card0 + { 9'd0, au_beq - ae_img0 };
end
// synthesis translate_off
always @(posedge clk) if (rst_n && au == AU_OPEN && (au_bq !== au_b || au_beq !== au_be || au_cb !== ae_card0 + { 9'd0, au_b - ae_img0 } ||
                          au_cl !== ae_card0 + { 9'd0, au_be - ae_img0 })) $display("[ide] ERROR %0t audio stream limits", $time);
// synthesis translate_on
// the 44.1 kHz tick (a fractional divider)
reg  [31:0] t_acc;
wire [32:0] t_nx    = { 1'b0, t_acc } + AU_HZ;
wire [32:0] t_clk   = CLK_HZ;
wire        a_tick  = t_nx >= t_clk;

// ---------------------------------------------------------------- ring buffer (32 x 512 bytes)
// pointers count mod 64 (slot = low 5 bits), so a full ring (32) and an empty one differ; the counts are
// differences, so the CPU's and the card's updates in the same clock never collide
reg  [5:0]  rhead, rtail;                                     // read: oldest unread sector, sector being received
reg  [31:0] rhead_blk;                                        // card block of rhead
reg  [5:0]  whead, wtail;                                     // write: next sector to the card, sector the CPU fills
wire [5:0]  rcnt  = rtail - rhead;                            // read: complete sectors from rhead
wire [5:0]  wfill = wtail - whead;                            // write: complete sectors waiting for the card
wire [31:0] m_end = m_sectors;
wire [31:0] rlim  = rhead_blk + 32'd32;
// (sys100 P9) the block after the last one read, and that it is on the disk (registers: they stand still while the audio has
// the card, which is when AU_REST uses them; a sector the CPU takes moves rhead and rhead_blk together)
reg  [31:0] rt_blk;
reg         rt_ok;
always @(posedge clk) begin rt_blk <= rhead_blk + { 26'd0, rcnt }; rt_ok <= rt_blk < m_end; end
// synthesis translate_off
always @(posedge clk) if (rst_n && au == AU_REST && au_kind == 2'd2 && rvalid && !flush &&
                          (rt_blk !== rhead_blk + { 26'd0, rcnt } || rt_ok !== (rhead_blk + { 26'd0, rcnt } < m_end)))
    $display("[ide] ERROR %0t next disk block", $time);
// synthesis translate_on
// (registered, 85 MHz: the add and compare were in front of sd_host's clock-stop decision. One clock late is safe:
// the limit only grows as the CPU reads, and a new read's first block ends long after rhead_blk is reloaded.)
// The CD's stream: up to its extent's end or 32 blocks past the oldest unread one (two clocks late: the stream is
// closed while the extent changes, and reopened after the new one is in)
reg         cvalid;                                           // the ring holds the CD's stream
reg  [22:0] cd_rh, cd_tl;                                     // CD: image block of rhead / of the block arriving
reg  [22:0] e_img0, e_end;                                    // the stream's extent: first image block, end
reg  [31:0] e_card0;                                          // ... its first card block
reg  [22:0] cd_limg;
wire [23:0] cd_rh32 = { 1'b0, cd_rh } + 24'd32;
always @(posedge clk) cd_limg <= (cd_rh32 < { 1'b0, e_end }) ? cd_rh32[22:0] : e_end;
reg  [31:0] rd_limit_q;
always @(posedge clk) rd_limit_q <= (FDA && fd_rd) ? fd_lim : au_rd ? au_lim : au_own ? 32'd0 :       // (the audio's turn: its blocks / park)
                                    cvalid ? e_card0 + { 9'd0, cd_limg - e_img0 } : (rlim < m_end) ? rlim : m_end;
assign rd_limit = rd_limit_q;
assign wr_avail = (FDA && fd_wr) || (wfill != 6'd0 && !au_own);
assign wr_rd    = (FDA && fd_own) ? fb_q : b_rd;                  // (the audio's turn: the write stream idles)

reg  [31:0] ram [0:4095];
reg  [11:0] a_addr;
reg  [3:0]  a_we;
reg  [31:0] a_wd;
reg  [31:0] a_rd;
always @(posedge clk) begin                                   // port A: the CPU (PIO)
    if (a_we[0]) ram[a_addr][7:0]   <= a_wd[7:0];
    if (a_we[1]) ram[a_addr][15:8]  <= a_wd[15:8];
    if (a_we[2]) ram[a_addr][23:16] <= a_wd[23:16];
    if (a_we[3]) ram[a_addr][31:24] <= a_wd[31:24];
    a_rd <= ram[a_addr];
end
always @(posedge clk) begin id_q <= idram[a_addr[6:0]]; id_qa <= a_addr[6:0]; end
wire [11:0] b_addr = sd_rd_open ? { rtail[4:0], rd_wa } : { whead[4:0], wr_ra };
always @(posedge clk) begin                                   // port B: the SD side
    if (rd_we && !au_rd && !(FDA && fd_rd)) ram[b_addr] <= rd_wd;
    b_rd <= ram[b_addr];
end

// ---------------------------------------------------------------- task file
reg  [7:0]  features, sector_count, hob_nsector, sector, hob_sector, hob_lcyl, hob_hcyl;
reg  [15:0] cylinder;
reg  [3:0]  head;
reg         lba_mode, drive_select, nien, srst;
reg  [4:0]  mult;                                             // SET MULTIPLE count (0: off)
reg         st_bsy, st_drdy, st_err, st_drq;
reg  [7:0]  error_reg;
reg  [3:0]  idx_cnt;
reg         idx_first;
wire [7:0]  status = drive_select ? 8'h00 :
                     { st_bsy, st_drdy, 1'b0, 1'b1, st_drq, 1'b0, idx_cnt == 4'd0 && idx_first, st_err };

// ---------------------------------------------------------------- CD-ROM drive (the slave): state
localparam integer DB = (CD_DISCS >= 128) ? 7 : (CD_DISCS >= 64) ? 6 : 5;   // disc index bits
localparam integer XB = DB + 5;                               // extent index bits (32 per disc slot)
localparam integer TB = DB + 5;                               // disc table dword address bits (32 per disc)
localparam integer PB = DB + 4;                               // track pool index bits (16 tracks per disc slot)
`ifdef CD_AUDIO
localparam CDA = 1'b1;                                        // tracks (and, P4, CD audio)
`else
localparam CDA = 1'b0;
`endif
reg         cd_on, cd_lock, cd_tv;
reg  [15:0] cd_ptr;                                           // the port's dword pointer
reg  [2:0]  cd_rgn;                                           // ... its region: 0 extents, 1 disc table, 2 control, 3 tracks
                                                              //     (FLOPPY) 4 sector buffer, 5 floppy command / status
reg  [95:0] p_hold;                                           // a track's dwords 0-2, until dword 3 comes
reg  [22:0] x_hold;                                           // an extent's image block, until its card block comes
wire        cd_dsel = drive_select && cd_on;                  // the slave answers
// the disc in the drive
reg         m_present, m_loaded, m_changed;                   // a disc in / one was loaded (eject keeps it) / UNIT ATTENTION due
reg  [1:0]  m_evt;                                            // media event: 0 none, 2 new medium, 3 removal
reg  [11:0] m_first, m_count;                                 // its extents
reg  [20:0] m_size;                                           // 2048-byte sectors
reg  [23:0] m_msf;                                            // lead-out as { M, S, F }
reg  [7:0]  m_idx;
reg  [11:0] m_tfirst;                                         // its tracks in the pool (count 0: one data track, as before)
reg  [6:0]  m_tcnt, m_tnum;                                   // ... how many, the first one's number
reg  [22:0] m_img;                                            // its image size in blocks
reg  [18:0] m_lout;                                           // its lead-out LBA
wire [22:0] d_end = m_img;                                    // image end in blocks
// ATAPI registers
reg         c_bsy, c_drdy, c_dsc, c_drq, c_err, c_irq;
reg  [7:0]  c_error, c_sc, c_sec, c_feat;
reg  [15:0] c_cyl;                                            // byte count (and the signature's EB14h)
wire [7:0]  c_status = { c_bsy, c_drdy, 1'b0, c_dsc, c_drq, 2'b00, c_err };
reg  [95:0] pkt;                                              // the command packet, byte 0 in bits 7-0
reg  [3:0]  c_poff;
reg  [3:0]  s_key;                                            // sense
reg  [7:0]  s_asc, s_ascq;
reg  [4:0]  ck;                                               // command state
reg  [4:0]  rid;                                              // reply (ROM slot)
reg         cdrep;                                            // PIO data from the reply ROM (else the ring)
reg         c_data, c_out, c_ata, c_chk;                      // READ data / data out (discarded) / ATA command / CHECK
reg  [7:0]  c_op;
reg  [15:0] c_bcl;                                            // byte count limit of this PACKET
reg  [15:0] c_alloc;
reg  [31:0] c_left;                                           // bytes after this DRQ block
reg  [15:0] c_bleft;                                          // bytes left in this DRQ block
reg  [22:0] c_b;                                              // READ: the image block wanted
reg  [11:0] s_lo, s_hi, s_mid, e_idx;                         // binary search; the stream's extent
reg  [2:0]  mg;                                               // the CD stream's extent changes
reg  [11:0] x_ra;
reg  [2:0]  ld;                                               // loading a disc from the table
reg  [DB-1:0] ld_idx;
reg  [4:0]  ld_w;
reg  [7:0]  ld_fl;
localparam [4:0] C_IDLE = 5'd0, C_PKT = 5'd1, C_DEC = 5'd2, C_DEC2 = 5'd3, C_RD0 = 5'd4, C_RSTOP = 5'd5,
                 C_SRCH = 5'd6, C_SW = 5'd7, C_SCMP = 5'd8, C_SX0 = 5'd9, C_SX1 = 5'd10, C_SX2 = 5'd11, C_SX3 = 5'd12,
                 C_ROPEN = 5'd13, C_CHUNK = 5'd14, C_RWAIT = 5'd15, C_PF0 = 5'd16, C_PF1 = 5'd17, C_XFER = 5'd18,
                 C_DONE = 5'd19, C_CAP = 5'd20, C_T0 = 5'd21, C_T1 = 5'd22, C_T2 = 5'd23, C_T3 = 5'd24, C_T4 = 5'd25,
                 C_TM = 5'd26, C_PL0 = 5'd27, C_PL1 = 5'd28, C_P1 = 5'd29, C_Q0 = 5'd30, C_Q1 = 5'd31;
// PLAY / READ SUB-CHANNEL (CD_AUDIO): the lookup's use, the range, the position's reply fields
reg  [1:0]  c_lk;                                             // C_T0-C_T3 for: 0 READ, 1 PLAY, 2 the sub-channel
reg  [31:0] pl_s;
reg  [32:0] pl_e;
reg  [2:0]  q_st;                                             // the audio status reported
reg         q_i0, q_msf, q_ph;                                // index 0 (a gap), MSF addresses, converting rel
reg  [1:0]  q_fmt;
reg  [6:0]  q_tno;
reg  [3:0]  q_ctl;
reg  [18:0] q_abs, q_rel, mc_x;
reg  [23:0] q_amsf, q_rmsf;
reg  [6:0]  mc_m;
reg  [5:0]  mc_s;
// the track found by the lookup (C_T0-C_T2) and the READ's position in it
reg  [18:0] f_start;
reg  [20:0] f_count;                                          // (21 bits, as t_x: a disc without tracks can be 4 GB)
reg  [1:0]  f_mode;                                           // 0 cooked 2048, 1 raw MODE1, 2 raw MODE2 form 1, 3 audio
reg  [3:0]  f_ctl;
reg  [27:0] f_img16;
reg  [6:0]  f_ti;                                             // its index among the disc's tracks
reg  [20:0] t_x;                                              // the LBA looked up
reg         t_bad;                                            // ... READ: not all of it in the data track
reg  [20:0] t_relq;                                           // (sys100 C1: registered in C_T3, multiplied in C_TM)
wire [20:0] t_rel = t_x - f_start;                            // ... its sector in the track found
reg  [1:0]  c_mode;                                           // READ: the track's mode
reg  [11:0] c_sleft;                                          // READ: bytes left in the current 2048-byte sector
reg  [18:0] c_srem;                                           // READ: sectors left in the track from the current one
reg  [8:0]  c_off, cd_ro;                                     // READ: the first sector's byte in its block; the stream's
reg  [31:0] c_byte;                                           // READ: image byte of the first sector's data
// READ TOC from the pool (format 0): the first track listed, the entry count
reg  [6:0]  toc_t0, toc_n;
localparam [2:0] MG_IDLE = 3'd0, MG_STOP = 3'd1, MG_R0 = 3'd2, MG_R1 = 3'd3, MG_R2 = 3'd4, MG_R3 = 3'd5, MG_OPEN = 3'd6;

// extent RAM: { first image block (23), first card block (32) }; disc table: 32 dwords per disc
reg  [54:0] xram [0:(1 << XB) - 1];
reg  [54:0] x_q;
localparam integer TF = TB + (FDA ? 1 : 0);                   // (FLOPPY: the floppy images' half after the discs')
reg  [31:0] tram [0:(1 << TF) - 1];
reg  [31:0] t_q;
wire        x_eng = mg != MG_IDLE || (ck >= C_SRCH && ck <= C_SX3) || (au >= AU_X0 && au <= AU_X4);
wire [XB-1:0] x_a = x_eng ? x_ra[XB-1:0] : cd_ptr[XB:1];
wire [TB:0]   t_ax = (ld != 3'd0) ? { 1'b0, ld_idx, ld_w } : cd_ptr[TB:0];
wire [TF-1:0] t_a = t_ax[TF-1:0];
wire        cdp_wd = cp_write && cp_a3 && cp_a2;              // 889Ch write
wire        x_we = cdp_wd && !cd_lock && cd_rgn == 3'd0 && cd_ptr[0];
wire        t_we = cdp_wd && !cd_lock && cd_rgn == 3'd1;
wire        fb_we = FDA && cdp_wd && cd_rgn == 3'd4 && !fd_pend;
wire        fc_we = FDA && cdp_wd && cd_rgn == 3'd5;
always @(posedge clk) begin                                   // the floppy's sector buffer
    if ((fx_use ? fx_we : fb_we) || (FDA && fd_rd && rd_we)) fbuf[fd_own ? rd_wa : fx_use ? fx_a : cd_ptr[6:0]] <= fd_own ? rd_wd : fx_use ? fx_wd : cp_wd;
    fb_q <= fbuf[fd_own ? wr_ra : fx_use ? fx_a : cd_ptr[6:0]];
end
always @(posedge clk) begin
    if (x_we) xram[cd_ptr[XB:1]] <= { x_hold, cp_wd };
    x_q <= xram[x_a];
end
// (the table's write is registered: its port A takes the menu's reads when no write is due)
reg           t_we_q;
reg  [TF-1:0] t_wa_q;
reg  [31:0]   t_wd_q;
always @(posedge clk) begin t_we_q <= t_we; t_wa_q <= cd_ptr[TF-1:0]; t_wd_q <= cp_wd; end
wire [TF-1:0] t_pa = t_we_q ? t_wa_q : mn_ta[TF-1:0];
always @(posedge clk) begin
    if (t_we_q) tram[t_pa] <= t_wd_q;
    mn_tq <= tram[t_pa];
end
always @(posedge clk) t_q <= tram[t_a];
// track pool: { MSF + 150 (24, dword 3), image byte / 16 (28, dword 2), count (19, dword 1), control (4), mode (2),
// start LBA (19, dword 0) } = 96 bits used of the 128 the port writes (docs/CDROM_AUDIO.md 5.1)
reg  [95:0] pram [0:(1 << PB) - 1];
reg  [95:0] p_q;
// (sys100 G) the entry again and its end: the lookups (AU_N2, C_T2) compare registers, in their second clock
reg  [95:0] pw_q;
reg  [19:0] pw_end;
reg         n2_v, t2_v;
always @(posedge clk) begin
    pw_q <= p_q; pw_end <= { 1'b0, p_q[18:0] } + { 1'b0, p_q[43:25] };
    n2_v <= rst_n && au == AU_N2 && !n2_v; t2_v <= rst_n && ck == C_T2 && !t2_v;
end
wire [18:0] pw_start = pw_q[18:0];
wire [1:0]  pw_mode  = pw_q[20:19];
wire [3:0]  pw_ctl   = pw_q[24:21];
wire [18:0] pw_count = pw_q[43:25];
wire [27:0] pw_img16 = pw_q[71:44];
wire [23:0] pw_msf   = pw_q[95:72];
reg  [PB-1:0] k_pa;                                           // the track lookup's entry
wire [18:0] pq_start = p_q[18:0];
wire [1:0]  pq_mode  = p_q[20:19];
wire [3:0]  pq_ctl   = p_q[24:21];
wire [18:0] pq_count = p_q[43:25];
wire [27:0] pq_img16 = p_q[71:44];
wire [23:0] pq_msf   = p_q[95:72];
assign mn_ok      = cd_on && cd_tv;
assign mn_present = m_present;
assign mn_cur     = m_idx;
assign mf_ok      = FDA && cd_tv;
assign fx_q       = fb_q;
assign mf_present = f_pres;
assign mf_cur     = { 3'd0, f_idx };
// synthesis translate_off
always @(posedge clk) if (rst_n && CDA && cp_rq && cp_rq3 && cp_rq2 && cp_rgn_q == 3'd3 && au == AU_IDLE && pw_q !== p_q)
    $display("[ide] ERROR %0t pool read-back too early", $time);
// synthesis translate_on
reg         cp_half_q;
reg  [2:0]  cp_rgn_q;
reg  [1:0]  cp_dw_q;
wire [7:0]  cd_xb = XB;
wire [7:0]  cd_nd = CD_DISCS;
assign cd_prd = !cp_rq2 ? { cd_lock, cd_on, m_present, m_changed, cd_tv, CDA, FDA, ld != 3'd0, m_present ? m_idx : 8'hFF, cd_xb, cd_nd } :
                cp_rgn_q == 3'd0 ? (cp_half_q ? x_q[31:0] : { 9'd0, x_q[54:32] }) :
                cp_rgn_q == 3'd1 ? t_q :
                (FDA && cp_rgn_q == 3'd4) ? fb_q :
                (FDA && cp_rgn_q == 3'd5) ? { fd_pend, fd_err, f_chg, f_pres, 4'd0, f_pres ? { 3'd0, f_idx } : 8'hFF, 16'h4644 } :
                (CDA && cp_rgn_q == 3'd3) ? (cp_dw_q == 2'd0 ? { pw_ctl, pw_mode, 7'd0, pw_start } :
                                    cp_dw_q == 2'd1 ? { 13'd0, pw_count } :
                                    cp_dw_q == 2'd2 ? { 4'd0, pw_img16 } : { 8'd0, pw_msf }) :
                (CDA && cp_rgn_q == 3'd2) ? { 16'd0, u_cnt } : 32'd0;

// reply ROM (IDENTIFY PACKET DEVICE at 0-127, reply `rid` at 16 x rid) and the fields patched in
reg  [31:0] rrom [0:511];
reg  [8:0]  rom_aq;                                           // (sys100 Y4) the ROM behind its address register: same clock
wire [31:0] rep_q = rrom[rom_aq];
reg  [3:0]  rq_w;
// ---- mkcdreply: generated by tools/mkcdreply.py (do not edit by hand)
localparam [4:0] R_RS = 5'd8;
localparam [4:0] R_INQ = 5'd9;
localparam [4:0] R_RCAP = 5'd10;
localparam [4:0] R_TOC0L = 5'd11;
localparam [4:0] R_TOC0M = 5'd12;
localparam [4:0] R_TOCAAL = 5'd13;
localparam [4:0] R_TOCAAM = 5'd14;
localparam [4:0] R_TOC1L = 5'd15;
localparam [4:0] R_TOC1M = 5'd16;
localparam [4:0] R_MS01 = 5'd17;
localparam [4:0] R_MS0D = 5'd18;
localparam [4:0] R_MS0E = 5'd19;
localparam [4:0] R_MS2A = 5'd20;
localparam [4:0] R_MS3F = 5'd21;
localparam [4:0] R_GESNM = 5'd22;
localparam [4:0] R_GESNN = 5'd23;
localparam [4:0] R_GCONF = 5'd24;
localparam [4:0] R_SUB = 5'd25;
localparam [4:0] R_SUBQ = 5'd26;
localparam [4:0] R_IDP = 5'd0;
localparam [4:0] R_TOCX = 5'd27;                             // READ TOC format 0 from the track pool (generated)
localparam [4:0] R_SUBX = 5'd28;                             // READ SUB-CHANNEL formats 2 / 3: not valid (generated)
function [6:0] rlen_f(input [4:0] r);         // reply length in bytes (IDENTIFY: 512, below)
    case (r)
    R_RS: rlen_f = 7'd18;
    R_INQ: rlen_f = 7'd36;
    R_RCAP: rlen_f = 7'd8;
    R_TOC0L: rlen_f = 7'd20;
    R_TOC0M: rlen_f = 7'd20;
    R_TOCAAL: rlen_f = 7'd12;
    R_TOCAAM: rlen_f = 7'd12;
    R_TOC1L: rlen_f = 7'd12;
    R_TOC1M: rlen_f = 7'd12;
    R_MS01: rlen_f = 7'd16;
    R_MS0D: rlen_f = 7'd16;
    R_MS0E: rlen_f = 7'd24;
    R_MS2A: rlen_f = 7'd28;
    R_MS3F: rlen_f = 7'd60;
    R_GESNM: rlen_f = 7'd8;
    R_GESNN: rlen_f = 7'd4;
    R_GCONF: rlen_f = 7'd16;
    R_SUB: rlen_f = 7'd4;
    R_SUBQ: rlen_f = 7'd16;
    default: rlen_f = 7'd0;                                   // (R_TOCX: toc_len)
    endcase
endfunction
initial begin
    rrom[0] = 32'h000085C0;
    rrom[5] = 32'h454E4F50;
    rrom[6] = 32'h36433438;
    rrom[7] = 32'h20204431;
    rrom[8] = 32'h20202020;
    rrom[9] = 32'h20202020;
    rrom[11] = 32'h312E0000;
    rrom[12] = 32'h20203020;
    rrom[13] = 32'h4F502020;
    rrom[14] = 32'h3438454E;
    rrom[15] = 32'h53443620;
    rrom[16] = 32'h442D2043;
    rrom[17] = 32'h4D20524F;
    rrom[18] = 32'h20202020;
    rrom[19] = 32'h20202020;
    rrom[20] = 32'h20202020;
    rrom[21] = 32'h20202020;
    rrom[22] = 32'h20202020;
    rrom[23] = 32'h00002020;
    rrom[24] = 32'h02000000;
    rrom[25] = 32'h02000000;
    rrom[26] = 32'h00020000;
    rrom[32] = 32'h00000003;
    rrom[33] = 32'h00780000;
    rrom[34] = 32'h00000078;
    rrom[40] = 32'h0000001E;
    rrom[41] = 32'h40000210;
    rrom[42] = 32'h02104000;
    rrom[43] = 32'h40000000;
    rrom[128] = 32'h00000070;
    rrom[129] = 32'h0A000000;
    rrom[144] = 32'h21008005;
    rrom[145] = 32'h0000001F;
    rrom[146] = 32'h4E45504F;
    rrom[147] = 32'h20363834;
    rrom[148] = 32'h43204453;
    rrom[149] = 32'h4F522D44;
    rrom[150] = 32'h2020204D;
    rrom[151] = 32'h20202020;
    rrom[152] = 32'h20302E31;
    rrom[161] = 32'h00080000;
    rrom[176] = 32'h01011200;
    rrom[177] = 32'h00011400;
    rrom[179] = 32'h00AA1400;
    rrom[192] = 32'h01011200;
    rrom[193] = 32'h00011400;
    rrom[194] = 32'h00020000;
    rrom[195] = 32'h00AA1400;
    rrom[208] = 32'h01010A00;
    rrom[209] = 32'h00AA1400;
    rrom[224] = 32'h01010A00;
    rrom[225] = 32'h00AA1400;
    rrom[240] = 32'h01010A00;
    rrom[241] = 32'h00011400;
    rrom[256] = 32'h01010A00;
    rrom[257] = 32'h00011400;
    rrom[258] = 32'h00020000;
    rrom[272] = 32'h00000E00;
    rrom[274] = 32'h05000601;
    rrom[288] = 32'h00000E00;
    rrom[290] = 32'h0000060D;
    rrom[291] = 32'h4B003C00;
    rrom[304] = 32'h00001600;
    rrom[306] = 32'h00040E0E;
    rrom[307] = 32'h4B000000;
    rrom[308] = 32'hFF02FF01;
    rrom[320] = 32'h00001A00;
    rrom[322] = 32'h0000122A;
    rrom[323] = 32'h00290000;
    rrom[324] = 32'h0000C40A;
    rrom[325] = 32'hC40A1000;
    rrom[336] = 32'h00003A00;
    rrom[338] = 32'h05000601;
    rrom[340] = 32'h0000060D;
    rrom[341] = 32'h4B003C00;
    rrom[342] = 32'h00040E0E;
    rrom[343] = 32'h4B000000;
    rrom[344] = 32'hFF02FF01;
    rrom[346] = 32'h0000122A;
    rrom[347] = 32'h00290000;
    rrom[348] = 32'h0000C40A;
    rrom[349] = 32'hC40A1000;
    rrom[352] = 32'h10040600;
    rrom[368] = 32'h10800200;
    rrom[384] = 32'h0C000000;
    rrom[386] = 32'h04030000;
    rrom[387] = 32'h00000800;
    rrom[400] = 32'h00001500;
    rrom[416] = 32'h0C001500;
    rrom[417] = 32'h01011401;
end
// ---- mkcdreply end
function [31:0] be32(input [31:0] v); be32 = { v[7:0], v[15:8], v[23:16], v[31:24] }; endfunction
function [31:0] msf_lba(input [7:0] m, input [7:0] s, input [7:0] f);   // M:S:F - 150 (00:02:00 = LBA 0)
    msf_lba = { 24'd0, m } * 32'd4500 + { 24'd0, s } * 32'd75 + { 24'd0, f } - 32'd150;
endfunction
wire [7:0]  q_ast = (q_st == 3'd1) ? 8'h11 : (q_st == 3'd2) ? 8'h12 : (q_st == 3'd3) ? 8'h13 : (q_st == 3'd4) ? 8'h14 : 8'h15;
wire [31:0] m_last = { 11'd0, m_size } - 32'd1;
wire [31:0] msfw   = { m_msf[7:0], m_msf[15:8], m_msf[23:16], 8'h00 };
wire [7:0]  mtype  = m_present ? 8'h01 : 8'h70;               // 120 mm data disc / door closed, no disc
reg  [31:0] rep_p;
always @(*) begin
    rep_p = rep_q;
    case (rid)
    R_RS:    if (rq_w == 4'd0) rep_p[23:16] = { 4'd0, s_key };
             else if (rq_w == 4'd3) rep_p[15:0] = { s_ascq, s_asc };
    R_RCAP:  if (rq_w == 4'd0) rep_p = be32(m_last);
    R_TOC0L: if (rq_w == 4'd4) rep_p = be32({ 11'd0, m_size });
    R_TOC0M: if (rq_w == 4'd4) rep_p = msfw;
    R_TOCAAL: if (rq_w == 4'd2) rep_p = be32({ 11'd0, m_size });
    R_TOCAAM: if (rq_w == 4'd2) rep_p = msfw;
    R_MS01, R_MS0D, R_MS0E, R_MS2A, R_MS3F: if (rq_w == 4'd0) rep_p[23:16] = mtype;
    R_GESNM: if (rq_w == 4'd1) rep_p = { 16'd0, 6'd0, m_present, 1'b0, 6'd0, m_evt };
    R_TOCX:  rep_p = tocx_w;
    R_SUB:   if (CDA && rq_w == 4'd0) rep_p = { 16'd0, q_ast, 8'd0 };
    R_SUBQ:  if (CDA) rep_p = (rq_w == 4'd0) ? { 8'h0C, 8'h00, q_ast, 8'h00 } :
                              (rq_w == 4'd1) ? { q_i0 ? 8'd0 : 8'd1, 1'b0, q_tno, 4'h1, q_ctl, 8'h01 } :
                              (rq_w == 4'd2) ? (q_msf ? { q_amsf[7:0], q_amsf[15:8], q_amsf[23:16], 8'd0 } : be32({ 13'd0, q_abs })) :
                                               (q_msf ? { q_rmsf[7:0], q_rmsf[15:8], q_rmsf[23:16], 8'd0 } : be32({ 13'd0, q_rel }));
    R_SUBX:  rep_p = (rq_w == 4'd0) ? { 8'h14, 8'h00, q_ast, 8'h00 } : (rq_w == 4'd1) ? { 30'd0, q_fmt } : 32'd0;
    R_GCONF: if (rq_w == 4'd1) rep_p[31:24] = m_present ? 8'h08 : 8'h00;
             else if (rq_w == 4'd3) rep_p[23:16] = { 7'd0, m_present };
    default: ;
    endcase
end

// commands
reg  [7:0]  cur_cmd;
wire [7:0]  cv = io_writedata[31:24];
wire        cmd_go   = wr_cmd && !drive_select && !st_bsy;
wire        is_rd    = cv == 8'h20 || cv == 8'h21 || cv == 8'h24 || cv == 8'h29 || cv == 8'hC4;
wire        is_wr    = cv == 8'h30 || cv == 8'h34 || cv == 8'h39 || cv == 8'hC5;
wire        is_mul   = cv == 8'hC4 || cv == 8'h29 || cv == 8'hC5 || cv == 8'h39;
wire        is_48    = cv == 8'h24 || cv == 8'h29 || cv == 8'h34 || cv == 8'h39 || cv == 8'h42 || cv == 8'h27;
wire        c_rdmul  = cur_cmd == 8'hC4 || cur_cmd == 8'h29;
wire        c_wrmul  = cur_cmd == 8'hC5 || cur_cmd == 8'h39;
wire        c_48     = cur_cmd == 8'h24 || cur_cmd == 8'h29 || cur_cmd == 8'h34 || cur_cmd == 8'h39;
wire        c_rd     = cur_cmd == 8'h20 || cur_cmd == 8'h21 || cur_cmd == 8'h24 || cur_cmd == 8'h29 || cur_cmd == 8'hC4;
wire        c_wr     = cur_cmd == 8'h30 || cur_cmd == 8'h34 || cur_cmd == 8'h39 || cur_cmd == 8'hC5;
wire        c_id     = cur_cmd == 8'hEC;

// ---------------------------------------------------------------- command state
localparam [3:0] K_IDLE = 4'd0, K_CALC = 4'd1, K_CHECK = 4'd2, K_CARD = 4'd3, K_RSTOP = 4'd4, K_ROPEN = 4'd5,
                 K_RWAIT = 4'd6, K_PF0 = 4'd7, K_PF1 = 4'd8, K_XFER = 4'd9, K_WROOM = 4'd10, K_WDRAIN = 4'd11,
                 K_WSTOP = 4'd12, K_IDPF = 4'd13, K_PRE = 4'd14, K_PRE2 = 4'd15;
reg  [3:0]  k;
reg  [16:0] nsec;                                             // sectors left to transfer (CPU side)
reg  [4:0]  blk_left;                                         // sectors left in this DRQ block
reg  [31:0] lba;                                              // the next sector for the CPU (read) / to receive (write)
reg         lba_hi;                                           // LBA48 bits 47:32 not zero (always out of range)
reg         flush;                                            // stop the stream (reset / write) when the card is ready
reg         wr_fail;
wire [4:0]  blk_n = (c_rdmul || c_wrmul) ? ((nsec >= { 12'd0, mult }) ? mult : nsec[4:0]) : 5'd1;
// CHS -> LBA (DSP multiplies), registered (85 MHz: head -> multiply -> add -> lba was one clock): K_CALC comes the
// clock after the command write, and the task-file registers were written by earlier I/O writes.
reg  [29:0] chs_c;
reg  [12:0] chs_h;
always @(posedge clk) begin chs_c <= cylinder * m_spc; chs_h <= head * m_spt; end
wire        lba_bad = lba_hi || lba >= m_sectors;
// K_CHECK's tests, registered (85 MHz: mult -> blk_n -> lba + blk_n > m_sectors -> the abort / end report was one
// clock): K_PRE takes blk_n, lba_bad, lba < m_sectors; K_PRE2 rd_over; then K_CHECK (lba, nsec, mult do not change
// in K_PRE / K_PRE2: no CPU data moves while BSY is set)
reg  [4:0]  blk_q;
reg         lba_bad_q, lba_in_q, rd_over_q;
wire        rd_over = c_rdmul && lba_mode && (c_48 || m_sectors[31:28] == 4'd0) && lba + { 27'd0, blk_q } > m_sectors;
wire [31:0] tgt = lba;                         // card block of `lba`
wire        hit = (sd_rd_open || rv_re) && tgt == rhead_blk;              // the read starts where the read-ahead is

// CPU data pointer: slot + byte offset; cw = the word it is in
reg  [4:0]  cslot;
reg  [8:0]  coff;
reg  [31:0] wcur;
reg         idmode;
wire [11:0] cw   = { cslot, coff[8:2] };
// IDENTIFY: idram (block RAM) is read at port A's address, like the ring, so the same prefetch serves it
reg  [31:0] id_q;
reg  [6:0]  id_qa;
wire [15:0] w59  = (mult != 5'd0) ? (16'h0100 | { 11'd0, mult }) : 16'h0000;   // word 59: multiple setting
wire [31:0] id_p = (id_qa == 7'd29) ? { w59, id_q[15:0] } : id_q;
wire [31:0] p_rd = idmode ? id_p : cdrep ? rep_p : a_rd;      // the prefetched word
wire [8:0]  rom_a = (rid == R_IDP) ? { 2'b00, a_addr[6:0] } : { rid, a_addr[3:0] };
reg  [9:0]  rq_wx;                                            // (R_TOCX: the whole word index)
always @(posedge clk) begin rom_aq <= rom_a; rq_w <= a_addr[3:0]; rq_wx <= a_addr[9:0]; end
// R_TOCX: word 0 the header, then two words per entry (entry e = (w - 1) / 2; the last one is the lead-out)
wire [9:0]  tq_e   = (rq_wx - 10'd1) >> 1;
wire        tq_lo  = tq_e == { 3'd0, toc_n };                  // the lead-out entry
wire [6:0]  tq_tno = toc_t0 + tq_e[6:0];
wire [7:0]  tq_ac  = { 4'h1, tq_lo ? 4'h4 : pq_ctl };          // ADR 1, control (the lead-out: data)
wire [18:0] tq_lba = tq_lo ? m_lout : pq_start;
wire [23:0] tq_msf = tq_lo ? m_msf : pq_msf;
wire [9:0]  toc_dl = toc_len - 10'd2;                         // the TOC data length field
wire [31:0] tocx_w = (rq_wx == 10'd0) ? { 1'b0, m_tnum + m_tcnt - 7'd1, 1'b0, m_tnum, toc_dl[7:0], 6'd0, toc_dl[9:8] } :
                     rq_wx[0] ? { 8'd0, tq_lo ? 8'hAA : { 1'b0, tq_tno }, tq_ac, 8'd0 } :
                     (toc_msf ? { tq_msf[7:0], tq_msf[15:8], tq_msf[23:16], 8'd0 } : be32({ 13'd0, tq_lba }));
reg         toc_msf;
// the pool's read port: READ TOC's reply, the track lookup, else the BIOS's port (read-back)
wire        p_toc = cdrep && rid == R_TOCX;                   // READ TOC's reply reads the pool
wire        p_cmd = p_toc || (ck >= C_T0 && ck <= C_T2);      // (the command's reads first; the audio's retry)
wire        p_eng = p_cmd || au == AU_N1;
// READ TOC's entry: m_tfirst + (toc_t0 - m_tnum) + tx_e, the fixed part registered (it is set long before the host
// reads a pool word) and tx_e = (a_addr - 1) >> 1 = (a_addr >> 1) - 1 + a_addr[0]: one adder after the port's decode
reg  [PB-1:0] toc_bm1;
always @(posedge clk) toc_bm1 <= m_tfirst[PB-1:0] + { {(PB-7){1'b0}}, toc_t0 - m_tnum } - 1'b1;
wire [11:0] tx_a = (ck == C_PF0) ? cw : cw + 12'd1;           // (a_addr as a reply moves it: no jump over raw bytes)
// synthesis translate_off
always @(posedge clk) if (rst_n && p_toc && (ck == C_PF0 || ck == C_PF1 || ck == C_XFER) && !w2 && !wr_data && tx_a !== a_addr)
    $display("[ide] ERROR %0t READ TOC address", $time);
// synthesis translate_on
wire [PB+8:0] tx_hx = { {PB{1'b0}}, tx_a[9:1] };
wire [PB-1:0] p_ra = p_toc ? toc_bm1 + tx_hx[PB-1:0] + { {(PB-1){1'b0}}, tx_a[0] } :
                     (ck >= C_T0 && ck <= C_T2) ? k_pa : a_pi;
wire [PB-1:0] p_a = p_eng ? p_ra : cd_ptr[PB+1:2];
wire        p_we = CDA && cdp_wd && !cd_lock && cd_rgn == 3'd3 && cd_ptr[1:0] == 2'd3;
always @(posedge clk) begin
    if (p_we) pram[cd_ptr[PB+1:2]] <= { cp_wd[23:0], p_hold[91:64], p_hold[50:32], p_hold[31:28], p_hold[27:26], p_hold[18:0] };
    p_q <= pram[p_a];
end
wire [31:0] src0 = wcur;
wire [31:0] src1 = p_rd;
wire [63:0] dsh  = { src1, src0 } >> { coff[1:0], 3'b000 };
wire        rd_data = io_rv && !io_address && io_byteenable[0] && st_drq && (c_rd || c_id);
wire        wr_data = io_write && !io_address && io_byteenable[0] && st_drq && c_wr;
wire [9:0]  coff_n  = { 1'b0, coff } + { 7'd0, dsz };         // after this access
wire        sec_end = coff_n[9];                              // the access completes the sector
wire        word_x  = coff_n[9:2] != { 1'b0, coff[8:2] };     // ... moves to the next word
// writes: bytes at coff, possibly into two words
wire [63:0] wsh  = { 32'd0, io_writedata } << { coff[1:0], 3'b000 };
wire [7:0]  wbe  = ((dsz == 3'd4) ? 8'h0F : (dsz == 3'd2) ? 8'h03 : 8'h01) << coff[1:0];
reg         w2;                                               // second half of a write pending
reg  [31:0] w2d;
reg  [3:0]  w2be;
reg  [11:0] w2a;

// location after one more sector / the maximum (READ NATIVE MAX)
wire [27:0] l28n = { head, cylinder, sector } + 28'd1;
wire [47:0] l48n = { hob_hcyl, hob_lcyl, hob_sector, cylinder, sector } + 48'd1;
wire [27:0] l28m = (m_sectors[31:28] != 4'd0) ? 28'hFFFFFFF : m_sectors[27:0] - 28'd1;
wire [47:0] l48m = { 16'd0, m_sectors - 32'd1 };

// port A (CPU side): a write, its second half, the transfer's first word, or the word after the current one
always @(*) begin
    a_we = 4'd0; a_wd = wsh[31:0];
    if (w2) begin a_addr = w2a; a_we = w2be; a_wd = w2d; end
    else if (wr_data) begin a_addr = cw; a_we = wbe[3:0]; end
    else if (k == K_PF0 || ck == C_PF0) a_addr = cw;
    // (raw: the word after a sector's last is across the jump)
    // (sys100 C1) from the pointer alone, not the access in this clock (byte enables -> size -> cw + 2 -> the track pool's
    // address was 16 levels): the word is there two clocks after an access, and the next one comes three clocks later at the
    // earliest (avalon_wait1r; two without it)
    else if (ck == C_XFER && c_data && np_last) a_addr = np_w;
    else a_addr = cw + 12'd1;
end
// synthesis translate_off
reg io_rv_q;
always @(posedge clk) begin
    io_rv_q <= rst_n && (rd_data || rd_cd);
    if (rst_n && io_rv_q && (rd_data || rd_cd)) $display("[ide] ERROR %0t data reads on two clocks in a row", $time);
end
// synthesis translate_on

wire [7:0]  dh_val = 8'h80 | (lba_mode ? 8'h40 : 8'h00) | 8'h20 | (drive_select ? 8'h10 : { 4'd0, head });
wire [15:0] cyl_rd = drive_select ? (cd_on ? c_cyl : 16'hFFFF) : cylinder;
wire [7:0]  status_x = cd_dsel ? c_status : status;          // the selected device's
wire [7:0]  err_x  = cd_dsel ? c_error : error_reg;
wire [7:0]  sc_x   = cd_dsel ? c_sc : sector_count;
wire [7:0]  sec_x  = cd_dsel ? c_sec : sector;
wire        srst_go  = ide_3f6_write && ide_3f6_writedata[2];
wire        srst_end = ide_3f6_write && !ide_3f6_writedata[2] && srst;

reg         rvalid;                                           // the ring holds the read stream's data
// (26 Dec 2026) a turn's end does not open the disk's read-ahead again while the ring is full: the card got a CMD18, no clock,
// and at the next turn a CMD12, without a block sent (after a few of those a real card sent nothing more: docs/FLOPPY.md).
// rv_re: it is to be opened (at rt_blk) when there is room
reg         rv_re;
reg         rerr;                                             // the read stream ended on a bad block
reg         wr_started;                                       // the CMD25 stream of this command is open
reg         first;                                            // the command's first DRQ block
reg         init_tried;
reg         after_stop_wr;                                    // K_RSTOP: then a write (else a read)
reg         raise, lower;
reg  [31:0] lba0;                                             // the command's first sector


// ---- CD: decode helpers
wire        rd_cd  = io_rv && !io_address && io_byteenable[0] && cd_dsel && c_drq && ck == C_XFER && !c_out;
wire        wr_cd  = io_write && !io_address && io_byteenable[0] && cd_dsel && c_drq && (ck == C_PKT || (ck == C_XFER && c_out));
wire        cd_go  = wr_cmd && cd_dsel && (!c_bsy || cv == 8'h08);
// the packet's next bytes: the written lanes turned to where they go, a write enable per byte
wire [31:0] pk_rot = (c_poff[1:0] == 2'd0) ? io_writedata : (c_poff[1:0] == 2'd1) ? { io_writedata[23:0], io_writedata[31:24] } :
                     (c_poff[1:0] == 2'd2) ? { io_writedata[15:0], io_writedata[31:16] } : { io_writedata[7:0], io_writedata[31:8] };
wire [18:0] pk_we  = { 15'd0, io_byteenable } << c_poff;
wire [7:0]  p0 = pkt[7:0],   p1 = pkt[15:8],  p2 = pkt[23:16], p3 = pkt[31:24], p4 = pkt[39:32], p5 = pkt[47:40];
wire [7:0]  p6 = pkt[55:48], p7 = pkt[63:56], p8 = pkt[71:64], p9 = pkt[79:72];
wire [31:0] rd_lba = { p2, p3, p4, p5 };
reg  [31:0] rd_rend;                                          // READ's range (tracks: the lead-out); registered: it
always @(posedge clk) rd_rend <= (m_tcnt != 7'd0) ? { 13'd0, m_lout } : { 11'd0, m_size };   // changes at a load
wire [31:0] rd_len = (p0 == 8'h28) ? { 16'd0, p7, p8 } : { p6, p7, p8, p9 };
// (sys100 G) READ's range check registered: C_DEC decides in its second clock
reg         rd_out, dec_v;
always @(posedge clk) begin rd_out <= rd_lba >= rd_rend || rd_len > rd_rend - rd_lba; dec_v <= rst_n && ck == C_DEC && !dec_v; end
wire [3:0]  toc_fmt = (p2[3:0] != 4'd0) ? p2[3:0] : { 2'd0, p9[7:6] };   // (SFF-8020: the format in byte 9)
wire [9:0]  toc_len = { toc_n, 3'b000 } + 10'd12;          // 4 + 8 x (tracks + the lead-out)
wire [9:0]  rlen = (rid == R_IDP) ? 10'd512 : (rid == R_TOCX) ? toc_len : (rid == R_SUBX) ? 10'd24 : { 3'd0, rlen_f(rid) };
wire [11:0] s_mid_n = (s_lo + s_hi + 12'd1) >> 1;
// the DRQ block: at most the byte count limit (0: FFFEh), even; READ data in whole 2048-byte sectors up to the ring (16 KB)
wire [15:0] bcl_e  = (c_bcl == 16'd0) ? 16'hFFFE : c_bcl;
wire [15:0] bcl_ev = (bcl_e[15:1] == 15'd0) ? 16'd2 : { bcl_e[15:1], 1'b0 };
wire [15:0] cap0   = !c_data ? bcl_ev : (bcl_e[15:14] != 2'd0) ? 16'd16384 : (bcl_e[13:11] != 3'd0) ? { 2'd0, bcl_e[13:11], 11'd0 } : bcl_ev;
wire [15:0] cap    = (c_data && c_mode != 2'd0 && cap0 > 16'd12288) ? 16'd12288 : cap0;   // raw: 6 sectors fit the ring
reg  [15:0] cap_q;                                            // (sys100 C1) cap registered: C_CAP takes two clocks
reg         cap_v;
always @(posedge clk) begin cap_q <= cap; cap_v <= rst_n && ck == C_CAP && !cap_v; end
wire [15:0] chunk  = (c_left <= { 16'd0, cap_q }) ? c_left[15:0] : cap_q;
reg  [15:0] chunk_q;                                          // chunk, registered in C_CAP (c_left, c_bcl, c_data settled)
// raw sectors (modes 1 / 2): the CPU pointer jumps 304 bytes at a sector's end (2352 - 2048) unless it is the track's
// last; an access ends a sector when it takes the sector's last bytes
wire        cp_send   = c_sleft == { 9'd0, dsz };
wire        cp_skip   = c_mode != 2'd0 && cp_send && c_srem != 19'd1;
wire [9:0]  cp_e      = coff_n + (cp_skip ? 10'd304 : 10'd0);  // (at most 512 + 304)
wire        cp_adv    = cp_e[9];
wire [4:0]  cp_slot_n = cslot + { 4'd0, cp_adv };
wire        cp_wx     = word_x || cp_skip;
// the word after the current one in sector order: across the jump when the current word ends a sector
wire        np_last   = c_mode != 2'd0 && c_sleft <= 12'd4 && c_srem != 19'd1;
wire [10:0] np_p      = { 2'd0, coff } + { 8'd0, c_sleft[2:0] } + 11'd304;
wire [11:0] np_w      = { cslot + { 4'd0, np_p[9] }, np_p[8:2] };
// READ: ring bytes the DRQ block needs from rhead's block start (raw: its sector ends' jumps too); from the block's
// size (chunk_q), registered in C_CHUNK (the only way into C_RWAIT, where it is used)
wire [12:0] rw_so     = 13'd2048 - { 1'b0, c_sleft };
wire [16:0] rw_lb     = { 4'd0, rw_so } + { 1'b0, chunk_q } - 17'd1;   // the block's last byte, from the sector start
wire [4:0]  rw_nk     = (c_mode == 2'd0) ? 5'd0 : rw_lb[15:11];  // the jumps before it (never the track's last sector)
wire [17:0] rw_need_c = { 9'd0, coff } + { 2'd0, chunk_q } + { 5'd0, rw_nk, 8'd0 } + { 8'd0, rw_nk, 5'd0 } + { 9'd0, rw_nk, 4'd0 };   // + 304 x jumps
reg  [17:0] rw_need;
integer     i;
reg         hd_irq, craise;
assign      irq = hd_irq | c_irq;
task cd_cc(input [3:0] key, input [7:0] asc, input [7:0] ascq);   // CHECK CONDITION with this sense
    begin s_key <= key; s_asc <= asc; s_ascq <= ascq; c_chk <= 1'b1; ck <= C_DONE; end
endtask
task cd_reply(input [4:0] r, input [15:0] alloc);              // reply `r`, at most `alloc` bytes
    begin rid <= r; c_alloc <= alloc; cdrep <= 1'b1; ck <= C_DEC2; end
endtask
task cd_sig;                                                  // the ATAPI signature in the task file
    begin c_sc <= 8'h01; c_sec <= 8'h01; c_cyl <= 16'hEB14; end
endtask
task finish;                                                  // command done (no data / last data)
    begin st_drq <= 1'b0; st_bsy <= 1'b0; st_drdy <= 1'b1; st_err <= 1'b0; error_reg <= 8'h00; cur_cmd <= 8'd0;
          k <= K_IDLE; idmode <= 1'b0; end
endtask
task abort(input [7:0] e);
    begin st_err <= 1'b1; error_reg <= e; st_drq <= 1'b0; st_bsy <= 1'b0; st_drdy <= 1'b1; cur_cmd <= 8'd0;
          k <= K_IDLE; idmode <= 1'b0; raise = 1'b1; end
endtask

// the audio takes the card (the clock it decides: nobody else may start a request)
assign      pl_take = CDA && ck == C_P1 && (au == AU_IDLE || au == AU_SEG);
wire        au_take = CDA && au == AU_SEG && seg_sd && f_lvl <= 13'd3072 && (a_st == 3'd1 || a_st == 3'd2) &&
                      init_seen && card_ok && mg == MG_IDLE && !(ck >= C_RSTOP && ck <= C_ROPEN) &&
                      !req_rd && !req_wr && !req_stop && !req_init && !pl_take;
// the floppy takes it: a block is wanted, the reader is idle or between its turns, and the audio does not want this clock
wire        fd_take = FDA && fd_pend && !au_take && !pl_take && (au == AU_IDLE || (au == AU_SEG && (a_st == 3'd1 || a_st == 3'd2))) &&
                      init_seen && card_ok && mg == MG_IDLE && !(ck >= C_RSTOP && ck <= C_ROPEN) &&
                      !req_rd && !req_wr && !req_stop && !req_init;
wire        sd_rdy  = sd_ready && !au_own && !au_take && !fd_take;   // the card for everyone else
always @(posedge clk) begin
    req_init <= 1'b0; req_rd <= 1'b0; req_wr <= 1'b0; req_stop <= 1'b0; w2 <= 1'b0;
    raise = 1'b0; lower = rd_stat || (wr_cmd && !drive_select); craise = 1'b0;
    if (!rst_n) begin
        hd_irq <= 1'b0; io_readdata <= 32'd0; ide_3f6_readdata <= 8'd0;
        cd_on <= 1'b0; cd_lock <= 1'b0; cd_tv <= 1'b0; cd_ptr <= 16'd0; cd_rgn <= 3'd0;
        fx_rq <= 1'b0; fx_on <= 1'b0; fx_ins <= 1'b0; fx_done <= 1'b0; fx_err <= 1'b0;
        fd_pend <= 1'b0; fd_dir <= 1'b0; fd_own <= 1'b0; fd_rd <= 1'b0; fd_wr <= 1'b0; fd_err <= 1'b0;
        f_chg <= 1'b0; f_pres <= 1'b0; f_idx <= 5'd0; fd_blk <= 32'd0; fd_lim <= 32'd0;
        m_present <= 1'b0; m_loaded <= 1'b0; m_changed <= 1'b0; m_evt <= 2'd0; m_idx <= 8'd0;
        m_first <= 12'd0; m_count <= 12'd0; m_size <= 21'd0; m_msf <= 24'd0;
        m_tfirst <= 12'd0; m_tcnt <= 7'd0; m_tnum <= 7'd1; m_img <= 23'd0; m_lout <= 19'd0;
        c_bsy <= 1'b0; c_drdy <= 1'b0; c_dsc <= 1'b0; c_drq <= 1'b0; c_err <= 1'b0; c_irq <= 1'b0;
        c_error <= 8'h01; c_feat <= 8'd0; cd_sig; ck <= C_IDLE; cdrep <= 1'b0; rid <= R_IDP;
        s_key <= 4'd0; s_asc <= 8'd0; s_ascq <= 8'd0; cvalid <= 1'b0; mg <= MG_IDLE; ld <= 3'd0;
        cd_ro <= 9'd0; c_off <= 9'd0; c_mode <= 2'd0; c_sleft <= 12'd2048; c_srem <= 19'd0;
        au <= AU_IDLE; au_own <= 1'b0; au_rd <= 1'b0; au_kind <= 2'd0; a_st <= 3'd0; a_pos <= 19'd0; a_sc <= 10'd0;
        r_lba <= 19'd0; r_end <= 19'd0; r_done <= 1'b1; g_sec <= 19'd0; g_smp <= 10'd0; a_need <= 32'd0; a_lim <= 32'd0;
        f_wp <= 13'd0; f_rp <= 13'd0; f_nz <= 1'b0; u_cnt <= 16'd0; u_hold <= 1'b0; ae_v <= 1'b0; t_acc <= 32'd0;
        cd_l <= 16'd0; cd_r <= 16'd0; wr_n <= 32'd0; c_lk <= 2'd0; q_st <= 3'd0;
        features <= 8'd0; sector_count <= 8'd1; hob_nsector <= 8'd0; sector <= 8'd1; hob_sector <= 8'd0;
        hob_lcyl <= 8'd0; hob_hcyl <= 8'd0; cylinder <= 16'd0; head <= 4'd0;
        lba_mode <= 1'b0; drive_select <= 1'b0; nien <= 1'b0; srst <= 1'b0; mult <= 5'd0;
        st_bsy <= 1'b0; st_drdy <= 1'b1; st_err <= 1'b0; st_drq <= 1'b0; error_reg <= 8'h01;
        idx_cnt <= 4'd0; idx_first <= 1'b0; cur_cmd <= 8'd0; k <= K_IDLE; idmode <= 1'b0;
        rv_re <= 1'b0; rhead <= 6'd0; rtail <= 6'd0; rhead_blk <= 32'd0; rvalid <= 1'b0; rerr <= 1'b0;
        whead <= 6'd0; wtail <= 6'd0; wr_started <= 1'b0; wr_fail <= 1'b0; flush <= 1'b0;
        nsec <= 17'd0;
    end else begin
        ide_3f6_readdata <= status_x;
        // ---- register reads (data: below)
        io_readdata <=
            (io_rv && !io_address && io_byteenable[1:0] == 2'b10)  ? { 16'd0, err_x, 8'd0 } :
            (io_rv && !io_address && io_byteenable[2:0] == 3'b100) ? { 8'd0, sc_x, 16'd0 } :
            (io_rv && !io_address && io_byteenable == 4'b1000)     ? { sec_x, 24'd0 } :
            (io_rv &&  io_address && io_byteenable[0])             ? { 24'd0, cyl_rd[7:0] } :
            (io_rv &&  io_address && io_byteenable[1:0] == 2'b10)  ? { 16'd0, cyl_rd[15:8], 8'd0 } :
            (io_rv &&  io_address && io_byteenable[2:0] == 3'b100) ? { 8'd0, dh_val, 16'd0 } :
            (io_rv &&  io_address && io_byteenable == 4'b1000)     ? { status_x, 24'd0 } : 32'd0;
        if (!drive_select && (ide_3f6_read || rd_stat)) idx_cnt <= (idx_cnt == 4'd9) ? 4'd0 : idx_cnt + 4'd1;
        if (idx_cnt != 4'd0) idx_first <= 1'b1;

        // ---- SD side events (before the CPU's register writes: those win, as in hdd.v)
        if (rd_done && !au_rd && !(FDA && fd_rd) && (rvalid || cvalid)) begin
            if (rd_ok) begin rtail <= rtail + 6'd1; cd_tl <= cd_tl + 23'd1; end
            else rerr <= 1'b1;
        end
        if (wr_done && c_wr && wr_ok && !(FDA && fd_own)) begin
            whead <= whead + 6'd1; wr_n <= wr_n + 32'd1;
            // the task file follows the sectors written to the card
            if (lba_mode && c_48) { hob_hcyl, hob_lcyl, hob_sector, cylinder, sector } <= l48n;
            else if (lba_mode) { head, cylinder, sector } <= l28n;
            else if ({ 1'b0, sector } < m_spt) sector <= sector + 8'd1;
            else begin
                sector <= 8'd1;
                if ({ 1'b0, head } < m_heads - 5'd1) head <= head + 4'd1;
                else begin head <= 4'd0; if ({ 1'b0, cylinder } < m_cyls - 17'd1) cylinder <= cylinder + 16'd1; end
            end
            sector_count <= sector_count - 8'd1;
        end
        if (wr_done && c_wr && !wr_ok && !(FDA && fd_own)) wr_fail <= 1'b1;

        // ---- PIO data
        if (rd_data) begin
            io_readdata <= dsh[31:0];
            coff <= coff_n[8:0];
            if (word_x) wcur <= p_rd;
            if (sec_end && c_rd) begin
                cslot <= cslot + 5'd1; rhead <= rhead + 6'd1; rhead_blk <= rhead_blk + 32'd1;
                lba <= lba + 32'd1; nsec <= nsec - 17'd1; blk_left <= blk_left - 5'd1;
                if (lba_mode && c_48) { hob_hcyl, hob_lcyl, hob_sector, cylinder, sector } <= l48n;
                else if (lba_mode) { head, cylinder, sector } <= l28n;
                else if ({ 1'b0, sector } < m_spt) sector <= sector + 8'd1;
                else begin
                    sector <= 8'd1;
                    if ({ 1'b0, head } < m_heads - 5'd1) head <= head + 4'd1;
                    else begin head <= 4'd0; if ({ 1'b0, cylinder } < m_cyls - 17'd1) cylinder <= cylinder + 16'd1; end
                end
                sector_count <= sector_count - 8'd1;
                if (blk_left == 5'd1) begin
                    st_drq <= 1'b0;
                    if (nsec == 17'd1) finish;
                    else begin st_bsy <= 1'b1; k <= K_PRE; end
                end
            end else if (sec_end) finish;                           // IDENTIFY: one sector
        end
        if (wr_data) begin
            coff <= coff_n[8:0];
            if (wbe[7:4] != 4'd0) begin w2 <= 1'b1; w2a <= cw + 12'd1; w2be <= wbe[7:4]; w2d <= wsh[63:32]; end
            if (sec_end) begin
                cslot <= cslot + 5'd1; wtail <= wtail + 6'd1;
                lba <= lba + 32'd1; nsec <= nsec - 17'd1; blk_left <= blk_left - 5'd1;
                if (blk_left == 5'd1) begin
                    st_drq <= 1'b0; st_bsy <= 1'b1;
                    k <= (nsec == 17'd1) ? K_WDRAIN : K_PRE;
                end
            end
        end

        // ---- the command
        case (k)
        K_IDLE: if (flush && sd_rdy) begin
            if (sd_rd_open || sd_wr_open) req_stop <= 1'b1;
            flush <= 1'b0;
        end
        K_CALC: begin
            lba_hi <= lba_mode && c_48 && { hob_hcyl, hob_lcyl } != 16'd0;
            if (lba_mode && c_48) begin lba <= { hob_sector, cylinder, sector }; k <= K_PRE; end
            else if (lba_mode) begin lba <= { 4'd0, head, cylinder, sector }; k <= K_PRE; end
            else begin                                          // CHS: (DSP multiplies)
                lba <= { 2'd0, chs_c } + { 19'd0, chs_h } + { 24'd0, sector } - 32'd1;
                k <= K_PRE;
            end
        end
        K_PRE: begin
            blk_q <= blk_n; lba_bad_q <= lba_bad; lba_in_q <= !lba_hi && lba < m_sectors; k <= K_PRE2;
        end
        K_PRE2: begin rd_over_q <= rd_over; k <= K_CHECK; end
        K_CHECK:
            if (cur_cmd == 8'h70) begin if (lba_bad_q) abort(8'h04); else begin finish; raise = 1'b1; end end
            else if (c_rd && (lba_bad_q || rd_over_q)) begin
                if (lba_in_q && rd_over_q) begin                    // hdd.v: report the end
                    cylinder <= m_sectors[23:8]; sector <= m_sectors[7:0];
                    if (!c_48) head <= m_sectors[27:24];
                    else begin hob_hcyl <= 8'd0; hob_lcyl <= 8'd0; hob_sector <= m_sectors[31:24]; end
                end
                abort(8'h04);
            end
            else if (c_wr && lba_bad_q) abort(8'h04);
            else if (first) begin first <= 1'b0; init_tried <= 1'b0; lba0 <= lba; k <= K_CARD; end
            else k <= c_rd ? K_RWAIT : K_WROOM;
        K_CARD:                                                     // the card is up; the right stream state
            // (26 Dec 2026) ... decided only while the streams' state is this side's to see: a write that looked while the audio had
            // the card closed found no stream, and waited for ever behind the read-ahead the turn's end opened again
            if (!init_seen || au_own || req_rd || req_wr || req_stop) ;
            else if (!card_ok) begin
                if (init_tried && sd_rdy && !req_init) abort(8'h04);
                else if (!init_tried && sd_rdy) begin req_init <= 1'b1; init_tried <= 1'b1; end
            end
            else if (c_rd && rvalid && hit) begin
                k <= K_RWAIT;
            end
            else if (sd_rd_open || sd_wr_open) begin after_stop_wr <= c_wr; k <= K_RSTOP; end
            else if (c_rd) k <= K_ROPEN;
            else begin whead <= 6'd0; wtail <= 6'd0; wr_started <= 1'b0; wr_fail <= 1'b0; flush <= 1'b0;
                       rvalid <= 1'b0; k <= K_WROOM; end
        K_RSTOP: if (sd_rdy && !req_stop) begin
            if (sd_rd_open || sd_wr_open) req_stop <= 1'b1;
            else begin rvalid <= 1'b0; k <= K_CARD; end
        end
        // (26 Dec 2026) a stream may be open here: K_CARD came while the audio (or the floppy) had closed the read-ahead for its
        // turn, and the turn's end opened it again. Opening "over" it did nothing: the old stream's blocks went out as this read's
        K_ROPEN: if (sd_rdy && !req_rd && (sd_rd_open || sd_wr_open)) k <= K_RSTOP;
        else if (sd_rdy && !req_rd) begin
            rhead <= 6'd0; rtail <= 6'd0; rhead_blk <= tgt; rvalid <= 1'b1; rerr <= 1'b0; flush <= 1'b0;
            req_rd <= 1'b1; req_lba <= tgt; k <= K_RWAIT;
        end
        K_RWAIT:
            if (rcnt >= { 1'b0, blk_n }) begin cslot <= rhead[4:0]; coff <= 9'd0; blk_left <= blk_n; k <= K_PF0; end
            else if (rerr) abort(8'h40);
        K_PF0: k <= K_PF1;                                          // port A reads the first word
        K_PF1: begin wcur <= p_rd; st_drq <= 1'b1; st_bsy <= 1'b0; st_drdy <= 1'b1; error_reg <= 8'h00;
                     raise = 1'b1; k <= K_XFER; end
        K_IDPF: begin idmode <= 1'b1; cslot <= 5'd0; coff <= 9'd0; k <= K_PF0; end
        K_XFER: if (c_wr && wr_fail) abort(8'h04);
        K_WROOM:
            if (wr_fail) abort(8'h04);
            else if (6'd32 - wfill >= { 1'b0, blk_n }) begin
                cslot <= wtail[4:0]; coff <= 9'd0; blk_left <= blk_n;
                st_drq <= 1'b1; st_bsy <= 1'b0; st_drdy <= 1'b1; error_reg <= 8'h00; raise = 1'b1; k <= K_XFER;
            end
        K_WDRAIN:
            if (wr_fail) abort(8'h04);
            else if (wfill == 6'd0) k <= K_WSTOP;                  // (all received; the last one written)
        K_WSTOP: if (sd_rdy && !req_stop) begin
            if (sd_wr_open) req_stop <= 1'b1;
            else begin finish; raise = 1'b1; end
        end
        default: k <= K_IDLE;
        endcase
        // the write stream: opened once the command's first sector is in
        if (c_wr && !wr_started && wfill != 6'd0 && sd_rdy && !sd_rd_open && !sd_wr_open && !req_wr) begin
            req_wr <= 1'b1; req_lba <= lba0;
            wr_started <= 1'b1; wr_n <= 32'd0;
        end


        // ================================================================ CD audio (CD_AUDIO)
        // ---- the FIFO's writes (the card's words of the segment, a gap's silence)
        if (f_we) f_wp <= f_wp + 13'd1;
        if (fw_sd) a_need <= a_need + 32'd4;
        if (fw_gap) begin
            if (g_smp != 10'd0) g_smp <= g_smp - 10'd1;
            else begin g_sec <= g_sec - 19'd1; g_smp <= 10'd587; end
        end
        f_nz <= f_lvl != 13'd0;
        // ---- the output: a sample per tick while playing; dry (start, underrun): silence until 8 blocks are in
        t_acc <= a_tick ? t_nx[31:0] - CLK_HZ : t_nx[31:0];
        if (a_tick) begin
            if (a_st == 3'd1 && !u_hold && f_nz && f_lvl != 13'd0) begin
                cd_l <= f_q[15:0]; cd_r <= f_q[31:16]; f_rp <= f_rp + 13'd1;
                if (a_sc == 10'd587) begin a_sc <= 10'd0; a_pos <= a_pos + 19'd1; end else a_sc <= a_sc + 10'd1;
            end else begin
                cd_l <= 16'd0; cd_r <= 16'd0;
                if (a_st == 3'd1 && r_done && f_lvl == 13'd0) a_st <= 3'd3;                   // the play's end
                else if (a_st == 3'd1 && !u_hold) begin u_hold <= 1'b1; u_cnt <= u_cnt + 16'd1; end   // ran dry
            end
        end
        if (u_hold && (f_lvl >= 13'd1024 || r_done)) u_hold <= 1'b0;
        fx_done <= 1'b0;
        // ---- the disk's read-ahead, closed for a turn with a full ring: on when there is room again
        if (!rvalid || flush || ck == C_RSTOP || k == K_RSTOP || k == K_ROPEN) rv_re <= 1'b0;
        else if (rv_re && !rcnt[5] && sd_rdy && !sd_rd_open && !sd_wr_open && !req_rd && !req_wr && !req_stop && k != K_CARD) begin
            req_rd <= 1'b1; req_lba <= rt_blk; rv_re <= 1'b0;
        end
        // ---- the reader
        case (au)
        AU_IDLE: if (fd_take) begin au_own <= 1'b1; fd_own <= 1'b1; au <= AU_HOLD; end
        AU_SEG:
            if (pl_take) ;
            else if (a_st != 3'd1 && a_st != 3'd2) au <= AU_IDLE;
            else if (fd_take) begin au_own <= 1'b1; fd_own <= 1'b1; au <= AU_HOLD; end
            else if (au_take) begin au_own <= 1'b1; au <= AU_HOLD; end
            else if (g_zq && sg_v && !sg_lt && !r_done) au <= AU_N0;
        AU_HOLD:                                                    // the open stream: parked / idle, then closed
            if (req_stop || req_rd || req_wr) ;
            else if (sd_rd_open) begin
                if (sdp_q && own_q2 && sd_ready) begin
                    au_kind <= cvalid ? 2'd1 : rvalid ? 2'd2 : 2'd0; req_stop <= 1'b1; au <= AU_STOPW;
                end
            end else if (sd_wr_open) begin
                if (sd_ready && !wr_done) begin au_kind <= 2'd3; req_stop <= 1'b1; au <= AU_STOPW; end
            end else if (sd_ready) begin au_kind <= 2'd0; au <= (FDA && fd_own) ? AU_F0 : AU_X0; end
        AU_STOPW: if (!sd_rd_open && !sd_wr_open && sd_ready && !req_stop) au <= (FDA && fd_own) ? AU_F0 : AU_X0;
        // ---- the floppy's turn: one block, then its stream closed
        AU_F0: if (sd_ready && !sd_rd_open && !sd_wr_open && !req_rd && !req_wr) begin
            req_lba <= fd_blk; req_rd <= !fd_dir; req_wr <= fd_dir; fd_rd <= !fd_dir; fd_wr <= fd_dir; au <= AU_F1;
        end
        AU_F1:
            if (fd_dir ? wr_done : rd_done) begin fd_wr <= 1'b0; fd_err <= !(fd_dir ? wr_ok : rd_ok); au <= AU_F2; end
        AU_F2:                                                      // (a failed stream closed itself)
            if (!req_stop && sd_ready && !wr_done) begin
                if (sd_rd_open ? sdp_q : sd_wr_open) req_stop <= 1'b1;
                else if (!sd_rd_open && !sd_wr_open) begin
                    fd_rd <= 1'b0; fd_pend <= 1'b0; au <= AU_REST; fx_on <= 1'b0; fx_done <= fx_on; fx_err <= fd_err;
                end
            end
        AU_X0:                                                      // the extent holding au_b (on from the last one)
            if (ae_v && au_b >= ae_img0 && au_b < ae_end) au <= AU_XW;
            else if (ae_v && au_b >= ae_img0 && ae_idx + 12'd1 == m_first + m_count) begin
                if (a_st == 3'd1 || a_st == 3'd2) a_st <= 3'd4;     // past the image: an error
                au <= AU_REST;
            end else begin
                ae_idx <= (ae_v && au_b >= ae_img0) ? ae_idx + 12'd1 : m_first;
                x_ra   <= (ae_v && au_b >= ae_img0) ? ae_idx + 12'd1 : m_first;
                au <= AU_X1;
            end
        AU_XW: au <= AU_OPEN;                                       // (sys100 P9: au_bq / au_beq -> au_cb / au_cl)
        AU_X1: au <= AU_X2;
        AU_X2: begin
            ae_img0 <= x_q[54:32]; ae_card0 <= x_q[31:0];
            if (ae_idx + 12'd1 != m_first + m_count) begin x_ra <= ae_idx + 12'd1; au <= AU_X3; end
            else begin ae_end <= d_end; ae_v <= 1'b1; au <= AU_X0; end
        end
        AU_X3: au <= AU_X4;
        AU_X4: begin ae_end <= x_q[54:32]; ae_v <= 1'b1; au <= AU_X0; end
        AU_OPEN: if (sd_ready && !sd_rd_open && !sd_wr_open && !req_rd) begin
            req_rd <= 1'b1; req_lba <= au_cb;
            au_rd <= 1'b1; au_tl <= au_bq; au_bend <= au_beq; au_lim <= au_cl; au <= AU_RUN;
        end
        AU_RUN:
            if (rd_done) begin
                if (rd_ok) au_tl <= au_tl + 23'd1;
                else begin if (a_st == 3'd1 || a_st == 3'd2) a_st <= 3'd4; au <= AU_ASTOP; end   // (closed itself)
            end
            else if (au_tl == au_bend && sdp_q && sd_ready && !req_stop) begin req_stop <= 1'b1; au <= AU_ASTOP; end
        AU_ASTOP: if (!sd_rd_open && sd_ready && !req_stop) begin au_rd <= 1'b0; au <= AU_REST; end
        AU_REST: begin                                              // the stream that was open: on where it stopped
            case (au_kind)
            2'd1: if (cvalid) mg <= (cd_tl != e_end) ? MG_OPEN : (e_end != d_end) ? MG_STOP : MG_IDLE;
            2'd2: if (rvalid && !flush && rt_ok && rcnt[5]) rv_re <= 1'b1;
                  else if (rvalid && !flush && rt_ok) begin
                      req_rd <= 1'b1; req_lba <= rt_blk;
                  end
            2'd3: if (c_wr && wr_started && !wr_fail && !flush && k != K_IDLE && k != K_WSTOP &&
                      !(k == K_WDRAIN && wfill == 6'd0)) begin
                      req_wr <= 1'b1; req_lba <= lba0 + wr_n;
                  end
            default: ;
            endcase
            au_own <= 1'b0; fd_own <= 1'b0; au <= AU_SEG;
        end
        AU_N0: if (r_lba >= r_end) begin r_done <= 1'b1; au <= AU_SEG; end else au <= AU_N1;
        AU_N1: begin au_pok <= !p_cmd; au <= AU_N2; end            // the pool reads a_pi (unless a command does)
        AU_N2:
            if (!au_pok) au <= AU_N1;
            else if (!n2_v) ;                                       // (pw_q / pw_end)
            else if (r_lba < pw_start) begin                        // a gap: silence to the track (or the end)
                g_sec <= ((pw_start < r_end) ? pw_start : r_end) - r_lba; g_smp <= 10'd0;
                r_lba <= (pw_start < r_end) ? pw_start : r_end; au <= AU_SEG;
            end else if ({ 1'b0, r_lba } < pw_end) begin
                if (pw_mode != 2'd3) begin r_done <= 1'b1; au <= AU_SEG; end   // a data track ends the play
                else begin
                    n_img <= pw_img16; n_r0 <= r_lba - pw_start;
                    n_st <= pw_start;                               // (n_r1 a clock later, from the new r_lba: the segment's end)
                    r_lba <= (pw_end < { 1'b0, r_end }) ? pw_end[18:0] : r_end;
                    au <= AU_N3;
                end
            end else if (a_ti + 7'd1 < m_tcnt) begin
                a_ti <= a_ti + 7'd1; a_pi <= a_pi + { {(PB-1){1'b0}}, 1'b1 }; au <= AU_N1;
            end else begin r_done <= 1'b1; au <= AU_SEG; end         // past the last track
        AU_N3: begin n_r1 <= r_lba - n_st; au <= AU_N4; end
        AU_N4: begin
            a_need <= { n_img, 4'd0 } + { 13'd0, n_r0 } * 32'd2352;
            a_lim  <= { n_img, 4'd0 } + { 13'd0, n_r1 } * 32'd2352;
            au <= AU_SEG;
        end
        default: au <= AU_IDLE;
        endcase

        // ================================================================ CD-ROM drive (the slave)
        // ---- PIO: the packet, data in (reply ROM / ring), data out (MODE SELECT's, discarded)
        if (rd_cd) begin
            io_readdata <= dsh[31:0];
            if (c_data) begin
                cslot <= cp_slot_n; coff <= cp_e[8:0]; cd_ro <= cp_e[8:0];
                rhead <= rhead + { 5'd0, cp_adv }; cd_rh <= cd_rh + { 22'd0, cp_adv };
                c_sleft <= cp_send ? 12'd2048 : c_sleft - { 9'd0, dsz };
                if (cp_send) c_srem <= c_srem - 19'd1;
                if (cp_wx) wcur <= p_rd;
            end else begin
                coff <= coff_n[8:0];
                if (word_x) wcur <= p_rd;
                if (sec_end && cdrep) cslot <= cslot + 5'd1;     // (READ TOC's reply can pass 512 bytes)
            end
        end
        if (wr_cd && ck == C_PKT) begin
            for (i = 0; i < 12; i = i + 1)
                if (pk_we[i]) pkt[i * 8 +: 8] <= pk_rot[(i % 4) * 8 +: 8];
            c_poff <= c_poff + { 1'b0, dsz };
            if ({ 1'b0, c_poff } + { 2'b0, dsz } >= 5'd12) begin c_drq <= 1'b0; c_bsy <= 1'b1; ck <= C_DEC; end
        end
        if (rd_cd || (wr_cd && ck == C_XFER)) begin                // the DRQ block's bytes
            if (c_bleft <= { 13'd0, dsz }) begin
                c_drq <= 1'b0; c_bsy <= 1'b1;
                ck <= (c_left == 32'd0) ? C_DONE : C_CAP;
            end else c_bleft <= c_bleft - { 13'd0, dsz };
        end

        // ---- the command
        case (ck)
        C_DEC: if (dec_v) begin                                                // the packet
            c_op <= p0; c_chk <= 1'b0; c_data <= 1'b0; c_out <= 1'b0; cdrep <= 1'b0; cslot <= 5'd0; coff <= 9'd0; c_lk <= 2'd0;
            if (m_changed && p0 != 8'h12 && p0 != 8'h03 && p0 != 8'h4A) begin
                m_changed <= 1'b0; cd_cc(4'h6, 8'h28, 8'h00);         // UNIT ATTENTION: medium may have changed
            end else case (p0)
            8'h00: if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00); else ck <= C_DONE;          // TEST UNIT READY
            8'h03: cd_reply(R_RS, { 8'd0, p4 });                                       // REQUEST SENSE
            8'h12: cd_reply(R_INQ, { p3, p4 });                                        // INQUIRY
            8'h25: if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00); else cd_reply(R_RCAP, 16'd8);   // READ CAPACITY
            8'h28, 8'hA8:                                                              // READ(10) / READ(12)
                if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00);
                else if (rd_out) cd_cc(4'h5, 8'h21, 8'h00);
                else if (rd_len == 32'd0) ck <= C_DONE;
                else begin c_left <= { rd_len[20:0], 11'd0 }; t_x <= rd_lba[20:0]; c_data <= 1'b1; ck <= C_T0; end
            8'h43:                                                                     // READ TOC
                if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00);
                else if (toc_fmt == 4'd0 && m_tcnt != 7'd0) begin                       // (tracks: from the pool)
                    toc_msf <= p1[1];
                    if (p6 == 8'hAA) begin toc_t0 <= m_tnum + m_tcnt; toc_n <= 7'd0; cd_reply(R_TOCX, { p7, p8 }); end
                    else if (p6 <= { 1'b0, m_tnum + m_tcnt - 7'd1 }) begin
                        toc_t0 <= (p6 < { 1'b0, m_tnum }) ? m_tnum : p6[6:0];
                        toc_n  <= m_tnum + m_tcnt - ((p6 < { 1'b0, m_tnum }) ? m_tnum : p6[6:0]);
                        cd_reply(R_TOCX, { p7, p8 });
                    end else cd_cc(4'h5, 8'h24, 8'h00);
                end
                else if (toc_fmt == 4'd0 && p6 <= 8'd1) cd_reply(p1[1] ? R_TOC0M : R_TOC0L, { p7, p8 });
                else if (toc_fmt == 4'd0 && p6 == 8'hAA) cd_reply(p1[1] ? R_TOCAAM : R_TOCAAL, { p7, p8 });
                else if (toc_fmt == 4'd1) cd_reply(p1[1] ? R_TOC1M : R_TOC1L, { p7, p8 });
                else cd_cc(4'h5, 8'h24, 8'h00);
            8'h5A: case (p2[5:0])                                                      // MODE SENSE(10)
                6'h01: cd_reply(R_MS01, { p7, p8 });
                6'h0D: cd_reply(R_MS0D, { p7, p8 });
                6'h0E: cd_reply(R_MS0E, { p7, p8 });
                6'h2A: cd_reply(R_MS2A, { p7, p8 });
                6'h3F: cd_reply(R_MS3F, { p7, p8 });
                default: cd_cc(4'h5, 8'h24, 8'h00);
                endcase
            8'h55: begin c_out <= 1'b1; c_left <= { 16'd0, p7, p8 }; ck <= C_DEC2; end   // MODE SELECT(10): taken, ignored
            8'h1B: begin                                                               // START STOP UNIT
                if (p4[1] && !p4[0]) begin                                             // eject: no disc
                    a_st <= 3'd0;
                    if (m_present) begin m_present <= 1'b0; m_evt <= 2'd3; cvalid <= 1'b0; end
                end else if (p4[1] && p4[0] && m_loaded && !m_present) begin           // load: the disc back
                    m_present <= 1'b1; m_changed <= 1'b1; m_evt <= 2'd2;
                end
                ck <= C_DONE;
            end
            8'h1E: ck <= C_DONE;                                                       // PREVENT ALLOW MEDIUM REMOVAL
            8'h2B: if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00);                          // SEEK(10): stops the audio
                   else begin if (a_st == 3'd1 || a_st == 3'd2) a_st <= 3'd0; ck <= C_DONE; end
            8'h45, 8'hA5, 8'h47:                                                       // PLAY AUDIO(10) / (12) / MSF
                if (!CDA) cd_cc(4'h5, 8'h20, 8'h00);
                else if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00);
                else begin c_lk <= 2'd1; ck <= C_PL0; end
            8'h4B: if (!CDA) cd_cc(4'h5, 8'h20, 8'h00);                                // PAUSE / RESUME
                   else if (a_st == 3'd1 || a_st == 3'd2) begin a_st <= p8[0] ? 3'd1 : 3'd2; ck <= C_DONE; end
                   else cd_cc(4'h5, 8'h2C, 8'h00);                                     // (nothing playing: sequence error)
            8'h4E: if (!CDA) cd_cc(4'h5, 8'h20, 8'h00);                                // STOP PLAY / SCAN
                   else begin a_st <= 3'd0; ck <= C_DONE; end
            8'h4A: if (!p1[0]) cd_cc(4'h5, 8'h24, 8'h00);                              // GET EVENT STATUS (polled)
                   else cd_reply(p4[4] ? R_GESNM : R_GESNN, { p7, p8 });
            8'h46: cd_reply(R_GCONF, { p7, p8 });                                      // GET CONFIGURATION
            8'h42: if (!m_present) cd_cc(4'h2, 8'h3A, 8'h00);                          // READ SUB-CHANNEL
                   else if (!CDA || !p2[6]) begin q_st <= a_st; cd_reply(p2[6] ? R_SUBQ : R_SUB, { p7, p8 }); end
                   else if (p3 == 8'h02 || p3 == 8'h03) begin q_st <= a_st; q_fmt <= p3[1:0]; cd_reply(R_SUBX, { p7, p8 }); end
                   else begin                                                          // the position: its track
                       q_st <= a_st; q_msf <= p1[1]; q_i0 <= 1'b0; q_abs <= a_pos; t_x <= a_pos; c_lk <= 2'd2; ck <= C_T0;
                   end
            default: cd_cc(4'h5, 8'h20, 8'h00);                                        // invalid command
            endcase
        end
        C_DEC2: begin                                               // reply / data out: the bytes to move
            if (!c_out) c_left <= ({ 16'd0, c_alloc } < { 22'd0, rlen }) ? { 16'd0, c_alloc } : { 22'd0, rlen };
            ck <= ((c_out ? c_left[15:0] : c_alloc) == 16'd0 || (!c_out && rlen == 10'd0)) ? C_DONE : C_CAP;
        end
        C_RD0:                                                      // READ: from the read-ahead, else a new stream
            if (cvalid && cd_rh == c_b && cd_ro == c_off) begin coff <= c_off; ck <= C_CAP; end
            else begin cvalid <= 1'b0; ck <= C_RSTOP; end
        C_T0:                                                       // the track of t_x (no tracks: one data track)
            if (m_tcnt == 7'd0) begin
                f_start <= 19'd0; f_count <= m_size; f_mode <= 2'd0; f_ctl <= 4'h4; f_img16 <= 28'd0; f_ti <= 7'd0;
                ck <= C_T3;
            end else begin k_pa <= m_tfirst[PB-1:0]; f_ti <= 7'd0; ck <= C_T1; end
        C_T1: ck <= C_T2;                                           // (the pool reads k_pa)
        C_T2: if (t2_v)                                             // (pw_q / pw_end: its second clock)
            if (t_x >= pw_start && t_x < { 1'b0, pw_end }) begin
                f_start <= pw_start; f_count <= pw_count; f_mode <= pw_mode; f_ctl <= pw_ctl; f_img16 <= pw_img16;
                ck <= C_T3;
            end else if ((t_x < pw_start || f_ti + 7'd1 == m_tcnt) && c_lk == 2'd2) begin    // the position in a gap
                f_start <= pw_start; f_count <= pw_count; f_mode <= pw_mode; f_ctl <= pw_ctl; f_img16 <= pw_img16;
                q_i0 <= t_x < pw_start; ck <= C_T3;                 // (the next track, index 0; past the last: it)
            end else if (t_x < pw_start || f_ti + 7'd1 == m_tcnt) cd_cc(4'h5, 8'h64, 8'h00);   // a gap: not data
            else begin f_ti <= f_ti + 7'd1; k_pa <= k_pa + { {(PB-1){1'b0}}, 1'b1 }; ck <= C_T1; end
        C_T3:                                                       // READ: a data track holding all of it
            if (c_lk == 2'd1) begin                                 // PLAY: an audio track
                if (f_mode != 2'd3) cd_cc(4'h5, 8'h64, 8'h00); else ck <= C_P1;
            end
            else if (c_lk == 2'd2) ck <= C_Q0;                      // the sub-channel
            else begin                                              // (the check registered, decided in C_T4: 90 MHz)
                t_bad <= f_mode == 2'd3 || { 1'b0, t_rel } + { 1'b0, rd_len[20:0] } > { 1'b0, f_count };
                c_mode <= f_mode; c_srem <= f_count - (t_x - f_start); c_sleft <= 12'd2048;
                t_relq <= t_rel; ck <= C_TM;
            end
        C_TM: begin
            c_byte <= { f_img16, 4'd0 } + ((f_mode == 2'd0) ? { t_relq, 11'd0 } : { 11'd0, t_relq } * 32'd2352)
                      + ((f_mode == 2'd1) ? 32'd16 : (f_mode == 2'd2) ? 32'd24 : 32'd0);
            ck <= C_T4;
        end
        C_T4:
            if (t_bad) cd_cc(4'h5, 8'h64, 8'h00);
            else begin c_b <= c_byte[31:9]; c_off <= c_byte[8:0]; ck <= C_RD0; end
        C_PL0: begin                                                // PLAY: the range (start FF..: the position)
            if (c_op == 8'h47) begin
                pl_s <= ({ p3, p4, p5 } == 24'hFFFFFF) ? { 13'd0, a_pos } : msf_lba(p3, p4, p5);
                pl_e <= { 1'b0, msf_lba(p6, p7, p8) };
            end else begin
                pl_s <= (rd_lba == 32'hFFFFFFFF) ? { 13'd0, a_pos } : rd_lba;
                pl_e <= ((rd_lba == 32'hFFFFFFFF) ? { 14'd0, a_pos } : { 1'b0, rd_lba }) +
                        ((c_op == 8'h45) ? { 17'd0, p7, p8 } : { 1'b0, p6, p7, p8, p9 });
            end
            ck <= C_PL1;
        end
        C_PL1:
            if (pl_e == { 1'b0, pl_s }) ck <= C_DONE;               // nothing to play: GOOD
            else if (pl_e < { 1'b0, pl_s }) cd_cc(4'h5, 8'h24, 8'h00);
            else if (pl_s >= { 13'd0, m_lout } || pl_e > { 14'd0, m_lout }) cd_cc(4'h5, 8'h21, 8'h00);
            else begin t_x <= pl_s[18:0]; ck <= C_T0; end
        C_P1:                                                       // the reader starts it (between its turns)
            if (pl_take) begin
                f_rp <= f_wp; r_lba <= pl_s[18:0]; r_end <= pl_e[18:0]; a_pos <= pl_s[18:0]; a_sc <= 10'd0;
                a_pi <= k_pa; a_ti <= f_ti; r_done <= 1'b0; g_sec <= 19'd0; g_smp <= 10'd0; a_need <= 32'd0; a_lim <= 32'd0;
                a_st <= 3'd1; u_hold <= 1'b1; ae_v <= 1'b0; au <= AU_SEG; ck <= C_DONE;
            end
        C_Q0: begin                                                 // the sub-channel: addresses as MSF too
            q_tno <= m_tnum + f_ti; q_ctl <= f_ctl;
            q_rel <= (q_i0 || q_abs < f_start) ? 19'd0 : q_abs - f_start;
            mc_x <= q_abs + 19'd150; mc_m <= 7'd0; mc_s <= 6'd0; q_ph <= 1'b0; ck <= C_Q1;
        end
        C_Q1:                                                       // LBA -> MSF by subtraction (<= 160 clocks)
            if (mc_x >= 19'd4500) begin mc_x <= mc_x - 19'd4500; mc_m <= mc_m + 7'd1; end
            else if (mc_x >= 19'd75) begin mc_x <= mc_x - 19'd75; mc_s <= mc_s + 6'd1; end
            else if (!q_ph) begin
                q_amsf <= { 1'b0, mc_m, 2'd0, mc_s, 1'b0, mc_x[6:0] };
                mc_x <= q_rel; mc_m <= 7'd0; mc_s <= 6'd0; q_ph <= 1'b1;
            end else begin
                q_rmsf <= { 1'b0, mc_m, 2'd0, mc_s, 1'b0, mc_x[6:0] };
                cd_reply(R_SUBQ, { p7, p8 });
            end
        C_RSTOP: if (mg == MG_IDLE && init_seen && sd_rdy && !req_stop && !req_rd) begin
            if (!card_ok) cd_cc(4'h3, 8'h11, 8'h00);
            else if (sd_rd_open || sd_wr_open) req_stop <= 1'b1;
            else begin s_lo <= m_first; s_hi <= m_first + m_count - 12'd1; ck <= C_SRCH; end
        end
        C_SRCH:                                                     // the last extent starting at or before c_b
            if (s_lo == s_hi) begin x_ra <= s_lo; ck <= C_SX0; end
            else begin x_ra <= s_mid_n; s_mid <= s_mid_n; ck <= C_SW; end
        C_SW: ck <= C_SCMP;
        C_SCMP: begin
            if (x_q[54:32] <= c_b) s_lo <= s_mid; else s_hi <= s_mid - 12'd1;
            ck <= C_SRCH;
        end
        C_SX0: ck <= C_SX1;
        C_SX1: begin
            e_idx <= s_lo; e_img0 <= x_q[54:32]; e_card0 <= x_q[31:0];
            if (s_lo + 12'd1 != m_first + m_count) begin x_ra <= s_lo + 12'd1; ck <= C_SX2; end
            else begin e_end <= d_end; ck <= C_ROPEN; end
        end
        C_SX2: ck <= C_SX3;
        C_SX3: begin e_end <= x_q[54:32]; ck <= C_ROPEN; end
        C_ROPEN: if (sd_rdy && !sd_rd_open && !sd_wr_open && !req_rd) begin
            rhead <= 6'd0; rtail <= 6'd0; cd_rh <= c_b; cd_tl <= c_b; cvalid <= 1'b1; rvalid <= 1'b0; rerr <= 1'b0;
            cd_ro <= c_off; coff <= c_off;
            req_rd <= 1'b1; req_lba <= e_card0 + { 9'd0, c_b - e_img0 }; ck <= C_CAP;
        end
        C_CAP: if (cap_v) begin chunk_q <= chunk; ck <= C_CHUNK; end          // (85 MHz: c_bcl -> chunk -> c_left was one clock)
        C_CHUNK: begin                                              // the next DRQ block: its size in the byte count
            c_bleft <= chunk_q; c_left <= c_left - { 16'd0, chunk_q }; rw_need <= rw_need_c;
            if (!c_ata) c_cyl <= chunk_q;
            ck <= C_RWAIT;
        end
        C_RWAIT:
            if (!c_data) ck <= C_PF0;
            else if (!cvalid) cd_cc(4'h6, 8'h28, 8'h00);
            else if (rcnt != 6'd0 && { 3'd0, rcnt, 9'd0 } >= rw_need) begin cslot <= rhead[4:0]; ck <= C_PF0; end
            else if (rerr) begin cvalid <= 1'b0; cd_cc(4'h3, 8'h11, 8'h00); end
        C_PF0: ck <= C_PF1;                                         // port A / the ROM read the first word
        C_PF1: begin
            wcur <= p_rd; c_drq <= 1'b1; c_bsy <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b1;
            if (!c_ata) c_sc <= c_out ? 8'h00 : 8'h02;              // interrupt reason: data out / in
            craise = 1'b1; ck <= C_XFER;
        end
        C_DONE: begin                                               // status, interrupt reason "command done"
            c_bsy <= 1'b0; c_drq <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b1; c_err <= c_chk;
            c_error <= c_chk ? { s_key, 4'd0 } : 8'h00;
            if (!c_chk) begin s_key <= 4'd0; s_asc <= 8'd0; s_ascq <= 8'd0; end
            if (!c_chk && c_op == 8'h4A && rid == R_GESNM && !c_ata) m_evt <= 2'd0;
            if (!c_chk && c_op == 8'h42 && !c_ata && q_st >= 3'd3 && a_st == q_st) a_st <= 3'd0;   // 13h / 14h once
            if (!c_ata) c_sc <= 8'h03;
            cdrep <= 1'b0; craise = 1'b1; ck <= C_IDLE;
        end
        default: ;
        endcase

        // ---- the CD stream: at its extent's end, on to the next extent (close, look it up, reopen)
        if (!cvalid) mg <= MG_IDLE;
        else case (mg)
        MG_IDLE: if (sd_rd_open && cd_tl == e_end && e_end != d_end && rcnt < 6'd32 && sd_rdy && !req_stop && !req_rd)
            begin req_stop <= 1'b1; mg <= MG_STOP; end
        MG_STOP: if (!sd_rd_open && sd_rdy && !req_stop) begin x_ra <= e_idx + 12'd1; mg <= MG_R0; end
        MG_R0: mg <= MG_R1;
        MG_R1: begin
            e_idx <= e_idx + 12'd1; e_img0 <= x_q[54:32]; e_card0 <= x_q[31:0];
            if (e_idx + 12'd2 != m_first + m_count) begin x_ra <= e_idx + 12'd2; mg <= MG_R2; end
            else begin e_end <= d_end; mg <= MG_OPEN; end
        end
        MG_R2: mg <= MG_R3;
        MG_R3: begin e_end <= x_q[54:32]; mg <= MG_OPEN; end
        MG_OPEN: if (sd_rdy && !sd_rd_open && !sd_wr_open && !req_rd) begin
            req_rd <= 1'b1; req_lba <= e_card0 + { 9'd0, cd_tl - e_img0 }; mg <= MG_IDLE;
        end
        default: mg <= MG_IDLE;
        endcase

        // ---- the BIOS's port: pointer, lock, control; loading a disc from the table
        if (cp_read && cp_a3) begin cp_half_q <= cd_ptr[0]; cp_rgn_q <= cd_rgn; cp_dw_q <= cd_ptr[1:0]; end
        if (cp_write && cp_a3 && !cp_a2) begin
            cd_ptr <= cp_wd[15:0]; cd_rgn <= { FDA && cp_wd[18], cp_wd[17:16] };
            if (cp_wd[31]) cd_lock <= 1'b1;
        end
        if ((cdp_wd || (cp_read && cp_a3 && cp_a2)) && cd_rgn != 3'd2) cd_ptr <= cd_ptr + 16'd1;
        // ---- the floppy drive's command (FLOPPY)
        fd_lim <= fd_blk + 32'd1;
        fx_ins <= (fc_we && cd_ptr[0] && (cp_wd[3] || cp_wd[4]) && !cd_lock) || (FDA && mn_ld && mn_fd && cd_tv);
        if (FDA && fx_go) fx_rq <= 1'b1;
        if (fx_rq && !fd_pend && !fc_we) begin
            fx_rq <= 1'b0; fx_on <= 1'b1; fd_pend <= 1'b1; fd_dir <= fx_dir; fd_blk <= fx_lba; fd_err <= 1'b0;
        end
        if (fc_we && !cd_ptr[0] && !fd_pend) fd_blk <= cp_wd;
        if (fc_we && cd_ptr[0]) begin
            if ((cp_wd[1] || cp_wd[0]) && !fd_pend) begin fd_pend <= 1'b1; fd_dir <= cp_wd[1]; fd_err <= 1'b0; end
            if (cp_wd[2]) f_chg <= 1'b0;
            if (cp_wd[3] && !cd_lock) begin f_pres <= 1'b0; f_chg <= 1'b1; end
            if (cp_wd[4] && !cd_lock) begin f_pres <= 1'b1; f_chg <= 1'b1; f_idx <= cp_wd[12:8]; end
        end
        if (FDA && mn_ld && mn_fd && cd_tv) begin                   // the disc menu: another image, or none
            f_pres <= !mn_none; f_chg <= 1'b1; f_idx <= mn_idx[4:0];
        end
        if (cdp_wd && !cd_lock && cd_rgn == 3'd0 && !cd_ptr[0]) x_hold <= cp_wd[22:0];
        if (cdp_wd && !cd_lock && cd_rgn == 3'd3 && cd_ptr[1:0] != 2'd3) p_hold[cd_ptr[1:0] * 32 +: 32] <= cp_wd;
        if (cdp_wd && !cd_lock && cd_rgn == 3'd2) begin
            cd_on <= cp_wd[0];
            if (cp_wd[2] || cp_wd[1]) begin                        // no disc (and the old one's stream gone)
                if (m_present) m_evt <= 2'd3;
                a_st <= 3'd0;
                m_present <= 1'b0; m_loaded <= 1'b0; cvalid <= 1'b0;
            end
            if (cp_wd[1]) begin ld_idx <= cp_wd[8 +: DB]; ld_w <= 5'd16; ld <= 3'd1; end
            if (cp_wd[3]) cd_tv <= 1'b1;
        end
        if (x_we || t_we || p_we) cd_tv <= 1'b0;
        if (mn_ld && !(FDA && mn_fd) && cd_on && cd_tv && ld == 3'd0) begin            // the disc menu: as the control register
            if (m_present) m_evt <= 2'd3;
            a_st <= 3'd0;
            m_present <= 1'b0; m_loaded <= 1'b0; cvalid <= 1'b0;
            if (!mn_none) begin ld_idx <= mn_idx[DB-1:0]; ld_w <= 5'd16; ld <= 3'd1; end
        end
        case (ld)
        3'd1: begin ld_w <= 5'd17; ld <= 3'd2; end
        3'd2: begin ld_fl <= t_q[31:24]; m_count <= t_q[23:12]; m_first <= t_q[11:0]; ld_w <= 5'd18; ld <= 3'd3; end
        3'd3: begin m_size <= t_q[20:0]; ld_w <= 5'd19; ld <= 3'd4; end
        3'd4: begin m_msf <= t_q[23:0]; ld_w <= 5'd20; ld <= 3'd5; end
        3'd5: begin m_tnum <= t_q[25:19]; m_tcnt <= CDA ? t_q[18:12] : 7'd0; m_tfirst <= t_q[11:0]; ld_w <= 5'd21; ld <= 3'd6; end
        3'd6: begin m_img <= (m_tcnt == 7'd0) ? { m_size, 2'b00 } : t_q[22:0]; ld_w <= 5'd22; ld <= 3'd7; end
        3'd7: begin
            m_lout <= (m_tcnt == 7'd0) ? m_size[18:0] : t_q[18:0];
            m_idx <= { {(8 - DB){1'b0}}, ld_idx }; ld <= 3'd0;
            if (!ld_fl[0] && m_count != 12'd0 && m_size != 21'd0) begin
                m_present <= 1'b1; m_loaded <= 1'b1; m_changed <= 1'b1; m_evt <= 2'd2;
            end
        end
        default: ;
        endcase

        // ---- command start (the slave; DEVICE RESET even while busy)
        if (cd_go) begin
            c_err <= 1'b0; c_ata <= 1'b0; cdrep <= 1'b0; c_data <= 1'b0; c_out <= 1'b0;
            case (cv)
            8'hA0: if (c_feat[0]) begin                             // PACKET (no DMA)
                       c_error <= 8'h04; c_err <= 1'b1; c_bsy <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b0; c_drq <= 1'b0;
                       craise = 1'b1; ck <= C_IDLE;
                   end else begin
                       c_bcl <= c_cyl; c_poff <= 4'd0; c_drq <= 1'b1; c_bsy <= 1'b0; c_sc <= 8'h01; ck <= C_PKT;
                   end
            8'hA1: begin                                            // IDENTIFY PACKET DEVICE
                       rid <= R_IDP; cdrep <= 1'b1; c_ata <= 1'b1; c_left <= 32'd512; c_bcl <= 16'd512;
                       cslot <= 5'd0; coff <= 9'd0; c_bsy <= 1'b1; c_drq <= 1'b0; c_chk <= 1'b0; c_op <= 8'hA1;
                       ck <= C_CAP;
                   end
            8'h08: begin                                            // DEVICE RESET
                       cd_sig; a_st <= 3'd0; c_error <= 8'h01; c_bsy <= 1'b0; c_drdy <= 1'b0; c_dsc <= 1'b0; c_drq <= 1'b0;
                       ck <= C_IDLE;
                   end
            8'hE5: begin c_sc <= 8'hFF; c_bsy <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b1; c_drq <= 1'b0; c_error <= 8'h00;
                       craise = 1'b1; ck <= C_IDLE; end                // CHECK POWER MODE: active
            8'hE0, 8'hE1, 8'hE2, 8'hE3, 8'hEF:                      // standby / idle, SET FEATURES: taken
                   begin c_bsy <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b1; c_drq <= 1'b0; c_error <= 8'h00;
                       craise = 1'b1; ck <= C_IDLE; end
            default: begin                                          // IDENTIFY DEVICE and the disk's: aborted, signature
                       cd_sig; c_error <= 8'h04; c_err <= 1'b1; c_bsy <= 1'b0; c_drdy <= 1'b1; c_dsc <= 1'b0;
                       c_drq <= 1'b0; craise = 1'b1; ck <= C_IDLE;
                   end
            endcase
        end

        // ---- command start (BSY clear; a command during DRQ abandons that transfer)
        if (cmd_go) begin
            cvalid <= 1'b0; cdrep <= 1'b0;                          // (the ring is the disk's now)
            st_err <= 1'b0;
            if (k == K_XFER && c_wr) begin flush <= 1'b1; whead <= wtail; end
            idmode <= 1'b0;
            casez (cv)
            8'h1?: begin cylinder <= 16'd0; finish; raise = 1'b1; end                  // recalibrate
            8'h20, 8'h21, 8'h24, 8'h29, 8'hC4, 8'h30, 8'h34, 8'h39, 8'hC5:
                if (is_rd && !lba_mode && head == 4'd0 && cylinder == 16'd0 && sector == 8'd0) abort(8'h04);
                else if (is_mul && mult == 5'd0) abort(8'h04);
                else begin
                    cur_cmd <= cv; st_bsy <= 1'b1; st_drq <= 1'b0; error_reg <= 8'h00; first <= 1'b1; k <= K_CALC;
                    nsec <= is_48 ? (({ hob_nsector, sector_count } == 16'd0) ? 17'h10000 : { 1'b0, hob_nsector, sector_count })
                                  : ((sector_count == 8'd0) ? 17'd256 : { 9'd0, sector_count });
                end
            8'h70: begin
                cur_cmd <= cv; st_bsy <= 1'b1; st_drq <= 1'b0; error_reg <= 8'h00; k <= K_CALC;
            end
            8'h90: begin                                                                // diagnostics
                sector_count <= 8'd1; sector <= 8'd1; cylinder <= 16'd0; head <= 4'd0; drive_select <= 1'b0;
                error_reg <= 8'h01; st_drq <= 1'b0; raise = 1'b1; cur_cmd <= 8'd0; k <= K_IDLE;
            end
            8'h91: if ({ 1'b0, sector_count } != m_spt || (head != 4'd0 && { 1'b0, head } != m_heads - 5'd1)) abort(8'h04);
                   else begin st_bsy <= 1'b0; st_drdy <= 1'b1; st_drq <= 1'b0; raise = 1'b1; cur_cmd <= 8'd0; k <= K_IDLE; end
            8'hEC: begin cur_cmd <= cv; st_bsy <= 1'b1; st_drq <= 1'b0; error_reg <= 8'h00; k <= K_IDPF; end
            8'hEF: if ((features == 8'h03 && sector_count[7:3] != 5'd0 && sector_count[7:3] != 5'd1 &&
                        sector_count[7:3] != 5'd4 && sector_count[7:3] != 5'd8) ||
                       (features != 8'h03 && features != 8'h02 && features != 8'h82 && features != 8'hAA &&
                        features != 8'h55 && features != 8'hCC && features != 8'h66)) abort(8'h04);
                   else begin st_drdy <= 1'b1; raise = 1'b1; cur_cmd <= 8'd0; k <= K_IDLE; end
            8'h40, 8'h41, 8'h42: begin st_bsy <= 1'b0; st_drq <= 1'b0; st_drdy <= 1'b1; raise = 1'b1; cur_cmd <= 8'd0; k <= K_IDLE; end
            8'hC6: if (sector_count > 8'd16 || (sector_count != 8'd1 && sector_count != 8'd2 && sector_count != 8'd4 &&
                       sector_count != 8'd8 && sector_count != 8'd16)) abort(8'h04);
                   else begin mult <= sector_count[4:0]; finish; raise = 1'b1; end
            8'hE0, 8'hE1, 8'hE7, 8'hEA: begin finish; raise = 1'b1; end
            8'hE5: begin sector_count <= 8'hFF; finish; raise = 1'b1; end
            8'h27, 8'hF8: if (!lba_mode) abort(8'h04);
                   else begin
                       if (cv == 8'h27) { hob_hcyl, hob_lcyl, hob_sector, cylinder, sector } <= l48m;
                       else { head, cylinder, sector } <= l28m;
                       st_drdy <= 1'b1; raise = 1'b1; cur_cmd <= 8'd0; k <= K_IDLE;
                   end
            default: abort(8'h04);
            endcase
        end

        // ---- CPU register writes (after the command's updates: the CPU wins, as in hdd.v)
        if (wr_feat) features <= io_writedata[15:8];
        if (wr_cnt)  begin sector_count <= io_writedata[23:16]; hob_nsector <= sector_count; end
        if (wr_sec)  begin sector <= io_writedata[31:24]; hob_sector <= sector; end
        if (wr_cyl0) begin cylinder[7:0] <= io_writedata[7:0]; hob_lcyl <= cylinder[7:0]; end
        else if (wr_cyl1) begin cylinder[15:8] <= io_writedata[15:8]; hob_hcyl <= cylinder[15:8]; end
        if (wr_feat) c_feat <= io_writedata[15:8];                  // (the slave keeps its own copies)
        if (wr_cnt)  c_sc <= io_writedata[23:16];
        if (wr_sec)  c_sec <= io_writedata[31:24];
        if (wr_cyl0) c_cyl[7:0] <= io_writedata[7:0];
        else if (wr_cyl1) c_cyl[15:8] <= io_writedata[15:8];
        if (wr_dh)   begin drive_select <= io_writedata[20]; lba_mode <= io_writedata[22]; head <= io_writedata[19:16]; end

        // ---- device control (3F6h): nIEN, software reset
        if (ide_3f6_write) begin nien <= ide_3f6_writedata[1]; srst <= ide_3f6_writedata[2]; end
        if (srst_go) begin
            st_bsy <= 1'b1; st_drdy <= 1'b0; st_err <= 1'b0; st_drq <= 1'b0; error_reg <= 8'h01;
            nien <= 1'b0; lba_mode <= 1'b0; mult <= 5'd0; cur_cmd <= 8'd0; k <= K_IDLE; idmode <= 1'b0;
            flush <= 1'b1; rvalid <= 1'b0; rhead <= rtail; whead <= wtail;
            c_bsy <= 1'b1; c_drdy <= 1'b0; c_dsc <= 1'b0; c_drq <= 1'b0; c_err <= 1'b0; c_error <= 8'h01;
            ck <= C_IDLE; cdrep <= 1'b0; cvalid <= 1'b0; a_st <= 3'd0;
        end else if (srst_end) begin
            st_bsy <= 1'b0; st_drdy <= 1'b1;
            sector_count <= 8'd1; sector <= 8'd1; cylinder <= 16'd0; head <= 4'd0; drive_select <= 1'b0;
            c_bsy <= 1'b0; cd_sig;
        end

        // ---- IRQ 14 (the disk's and the slave's)
        if (srst_go) hd_irq <= 1'b0;
        else if (raise && !nien) hd_irq <= 1'b1;
        else if (lower) hd_irq <= 1'b0;
        if (srst_go) c_irq <= 1'b0;
        else if (craise && !nien) c_irq <= 1'b1;
        else if ((rd_stat || wr_cmd) && drive_select) c_irq <= 1'b0;
    end
end

endmodule
