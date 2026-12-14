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
module ide_sd_old #(
    parameter integer CLK_HZ    = 50_000_000,
    parameter [24:0] SD_TO_RD   = CLK_HZ / 4,   // 250 ms
    parameter [25:0] SD_TO_BUSY = CLK_HZ / 2    // 500 ms
)(
    input               clk,
    input               rst_n,

    output reg          irq,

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

    output      [15:0]  stat_retries,
    output              stat_slow,              // the SD clock fell back to 12.5 MHz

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
reg [31:0] m_sectors, m_base;
reg [7:0]  m_half;
reg [6:0]  id_wp;
reg [31:0] idram [0:127];
always @(posedge clk) begin
    if (!rst_n) begin
        m_cyls <= 17'd0; m_heads <= 5'd0; m_spt <= 9'd0; m_spc <= 14'd0; m_sectors <= 32'd0; m_base <= 32'd0;
        m_half <= 8'd0; id_wp <= 7'd0;                  // (25 MHz; sd_slow below)
    end else if (mgmt_write) case (mgmt_address)
        3'd0: begin idram[id_wp] <= mgmt_writedata; id_wp <= id_wp + 7'd1; end
        3'd1: m_cyls    <= mgmt_writedata[16:0];
        3'd2: m_heads   <= mgmt_writedata[4:0];
        3'd3: m_spt     <= mgmt_writedata[8:0];
        3'd4: m_spc     <= mgmt_writedata[13:0];
        3'd5: m_sectors <= mgmt_writedata;
        3'd6: m_base    <= mgmt_writedata;
        default: m_half <= mgmt_writedata[7:0];
    endcase
end

// ---------------------------------------------------------------- SD side
// 25 MHz falls back to 12.5 MHz for good (until the next reset) after 2 repeated blocks
// (CRC / timeout): a block's last tries (of 4) already run slow, so a card or wiring that does not take 25 MHz costs a
// few retries, not an error
reg         sd_slow;
always @(posedge clk) if (!rst_n) sd_slow <= 1'b0; else if (stat_retries >= 16'd2) sd_slow <= 1'b1;
assign      stat_slow = sd_slow;
wire        sd_ready, card_ok, init_done, sd_rd_open, sd_wr_open;
wire        rd_we, rd_done, rd_ok, wr_done, wr_ok;
wire [6:0]  rd_wa, wr_ra;
wire [31:0] rd_wd;
reg  [31:0] b_rd;
reg         req_init, req_rd, req_wr, req_stop;
reg  [31:0] req_lba;
wire [31:0] rd_limit;
wire        wr_avail;
sd_host #(.TO_RD(SD_TO_RD), .TO_BUSY(SD_TO_BUSY), .HALF_INIT(CLK_HZ / 781250 - 1), .CLK3(CLK_HZ > 50_000_000), .CLK4(CLK_HZ > 75_000_000)) sd (
    .clk(clk), .rst_n(rst_n), .run_half(m_half | { 7'd0, sd_slow }),
    .req_init(req_init), .req_rd(req_rd), .req_wr(req_wr), .req_stop(req_stop), .req_lba(req_lba),
    .ready(sd_ready), .card_ok(card_ok), .init_done(init_done), .rd_open(sd_rd_open), .wr_open(sd_wr_open),
    .rd_limit(rd_limit), .rd_we(rd_we), .rd_wa(rd_wa), .rd_wd(rd_wd), .rd_done(rd_done), .rd_ok(rd_ok),
    .wr_avail(wr_avail), .wr_ra(wr_ra), .wr_rd(b_rd), .wr_done(wr_done), .wr_ok(wr_ok),
    .stat_retries(stat_retries), .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
);
reg init_seen;                                                // the card's first init has finished
always @(posedge clk) init_seen <= !rst_n ? 1'b0 : init_seen | init_done;

// ---------------------------------------------------------------- ring buffer (32 x 512 bytes)
// pointers count mod 64 (slot = low 5 bits), so a full ring (32) and an empty one differ; the counts are
// differences, so the CPU's and the card's updates in the same clock never collide
reg  [5:0]  rhead, rtail;                                     // read: oldest unread sector, sector being received
reg  [31:0] rhead_blk;                                        // card block of rhead
reg  [5:0]  whead, wtail;                                     // write: next sector to the card, sector the CPU fills
wire [5:0]  rcnt  = rtail - rhead;                            // read: complete sectors from rhead
wire [5:0]  wfill = wtail - whead;                            // write: complete sectors waiting for the card
wire [31:0] m_end = m_base + m_sectors;
wire [31:0] rlim  = rhead_blk + 32'd32;
// (registered, 85 MHz: the add and compare were in front of sd_host's clock-stop decision. One clock late is safe:
// the limit only grows as the CPU reads, and a new read's first block ends long after rhead_blk is reloaded.)
reg  [31:0] rd_limit_q;
always @(posedge clk) rd_limit_q <= (rlim < m_end) ? rlim : m_end;
assign rd_limit = rd_limit_q;
assign wr_avail = wfill != 6'd0;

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
    if (rd_we) ram[b_addr] <= rd_wd;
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
                 K_WSTOP = 4'd12, K_IDPF = 4'd13;
reg  [3:0]  k;
reg  [16:0] nsec;                                             // sectors left to transfer (CPU side)
reg  [4:0]  blk_left;                                         // sectors left in this DRQ block
reg  [31:0] lba;                                              // the next sector for the CPU (read) / to receive (write)
reg         lba_hi;                                           // LBA48 bits 47:32 not zero (always out of range)
reg         flush;                                            // stop the stream (reset / write) when the card is ready
reg         wr_fail;
wire [4:0]  blk_n = (c_rdmul || c_wrmul) ? ((nsec >= { 12'd0, mult }) ? mult : nsec[4:0]) : 5'd1;
wire [29:0] chs_c = cylinder * m_spc;                         // CHS -> LBA (DSP multiplies)
wire [12:0] chs_h = head * m_spt;
wire        lba_bad = lba_hi || lba >= m_sectors;
wire        rd_over = c_rdmul && lba_mode && (c_48 || m_sectors[31:28] == 4'd0) && lba + { 27'd0, blk_n } > m_sectors;
wire [31:0] tgt = m_base + lba;                         // card block of `lba`
wire        hit = sd_rd_open && tgt == rhead_blk;              // the read starts where the read-ahead is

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
wire [31:0] p_rd = idmode ? id_p : a_rd;                      // the prefetched word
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
    else if (k == K_PF0) a_addr = cw;
    else a_addr = cw + ((rd_data && word_x) ? 12'd2 : 12'd1);
end

wire [7:0]  dh_val = 8'h80 | (lba_mode ? 8'h40 : 8'h00) | 8'h20 | (drive_select ? 8'h10 : { 4'd0, head });
wire [15:0] cyl_rd = drive_select ? 16'hFFFF : cylinder;
wire        srst_go  = ide_3f6_write && ide_3f6_writedata[2];
wire        srst_end = ide_3f6_write && !ide_3f6_writedata[2] && srst;

reg         rvalid;                                           // the ring holds the read stream's data
reg         rerr;                                             // the read stream ended on a bad block
reg         wr_started;                                       // the CMD25 stream of this command is open
reg         first;                                            // the command's first DRQ block
reg         init_tried;
reg         after_stop_wr;                                    // K_RSTOP: then a write (else a read)
reg         raise, lower;
reg  [31:0] lba0;                                             // the command's first sector

task finish;                                                  // command done (no data / last data)
    begin st_drq <= 1'b0; st_bsy <= 1'b0; st_drdy <= 1'b1; st_err <= 1'b0; error_reg <= 8'h00; cur_cmd <= 8'd0;
          k <= K_IDLE; idmode <= 1'b0; end
endtask
task abort(input [7:0] e);
    begin st_err <= 1'b1; error_reg <= e; st_drq <= 1'b0; st_bsy <= 1'b0; st_drdy <= 1'b1; cur_cmd <= 8'd0;
          k <= K_IDLE; idmode <= 1'b0; raise = 1'b1; end
endtask

always @(posedge clk) begin
    req_init <= 1'b0; req_rd <= 1'b0; req_wr <= 1'b0; req_stop <= 1'b0; w2 <= 1'b0;
    raise = 1'b0; lower = rd_stat || (wr_cmd && !drive_select);
    if (!rst_n) begin
        irq <= 1'b0; io_readdata <= 32'd0; ide_3f6_readdata <= 8'd0;
        features <= 8'd0; sector_count <= 8'd1; hob_nsector <= 8'd0; sector <= 8'd1; hob_sector <= 8'd0;
        hob_lcyl <= 8'd0; hob_hcyl <= 8'd0; cylinder <= 16'd0; head <= 4'd0;
        lba_mode <= 1'b0; drive_select <= 1'b0; nien <= 1'b0; srst <= 1'b0; mult <= 5'd0;
        st_bsy <= 1'b0; st_drdy <= 1'b1; st_err <= 1'b0; st_drq <= 1'b0; error_reg <= 8'h01;
        idx_cnt <= 4'd0; idx_first <= 1'b0; cur_cmd <= 8'd0; k <= K_IDLE; idmode <= 1'b0;
        rhead <= 6'd0; rtail <= 6'd0; rhead_blk <= 32'd0; rvalid <= 1'b0; rerr <= 1'b0;
        whead <= 6'd0; wtail <= 6'd0; wr_started <= 1'b0; wr_fail <= 1'b0; flush <= 1'b0;
        nsec <= 17'd0;
    end else begin
        ide_3f6_readdata <= status;
        // ---- register reads (data: below)
        io_readdata <=
            (io_rv && !io_address && io_byteenable[1:0] == 2'b10)  ? { 16'd0, error_reg, 8'd0 } :
            (io_rv && !io_address && io_byteenable[2:0] == 3'b100) ? { 8'd0, sector_count, 16'd0 } :
            (io_rv && !io_address && io_byteenable == 4'b1000)     ? { sector, 24'd0 } :
            (io_rv &&  io_address && io_byteenable[0])             ? { 24'd0, cyl_rd[7:0] } :
            (io_rv &&  io_address && io_byteenable[1:0] == 2'b10)  ? { 16'd0, cyl_rd[15:8], 8'd0 } :
            (io_rv &&  io_address && io_byteenable[2:0] == 3'b100) ? { 8'd0, dh_val, 16'd0 } :
            (io_rv &&  io_address && io_byteenable == 4'b1000)     ? { status, 24'd0 } : 32'd0;
        if (!drive_select && (ide_3f6_read || rd_stat)) idx_cnt <= (idx_cnt == 4'd9) ? 4'd0 : idx_cnt + 4'd1;
        if (idx_cnt != 4'd0) idx_first <= 1'b1;

        // ---- SD side events (before the CPU's register writes: those win, as in hdd.v)
        if (rd_done && rvalid) begin
            if (rd_ok) rtail <= rtail + 6'd1;
            else rerr <= 1'b1;
        end
        if (wr_done && c_wr && wr_ok) begin
            whead <= whead + 6'd1;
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
        if (wr_done && c_wr && !wr_ok) wr_fail <= 1'b1;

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
                    else begin st_bsy <= 1'b1; k <= K_CHECK; end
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
                    k <= (nsec == 17'd1) ? K_WDRAIN : K_CHECK;
                end
            end
        end

        // ---- the command
        case (k)
        K_IDLE: if (flush && sd_ready) begin
            if (sd_rd_open || sd_wr_open) req_stop <= 1'b1;
            flush <= 1'b0;
        end
        K_CALC: begin
            lba_hi <= lba_mode && c_48 && { hob_hcyl, hob_lcyl } != 16'd0;
            if (lba_mode && c_48) begin lba <= { hob_sector, cylinder, sector }; k <= K_CHECK; end
            else if (lba_mode) begin lba <= { 4'd0, head, cylinder, sector }; k <= K_CHECK; end
            else begin                                          // CHS: (DSP multiplies)
                lba <= { 2'd0, chs_c } + { 19'd0, chs_h } + { 24'd0, sector } - 32'd1;
                k <= K_CHECK;
            end
        end
        K_CHECK:
            if (cur_cmd == 8'h70) begin if (lba_bad) abort(8'h04); else begin finish; raise = 1'b1; end end
            else if (c_rd && (lba_bad || rd_over)) begin
                if (!lba_hi && lba < m_sectors && rd_over) begin   // hdd.v: report the end
                    cylinder <= m_sectors[23:8]; sector <= m_sectors[7:0];
                    if (!c_48) head <= m_sectors[27:24];
                    else begin hob_hcyl <= 8'd0; hob_lcyl <= 8'd0; hob_sector <= m_sectors[31:24]; end
                end
                abort(8'h04);
            end
            else if (c_wr && lba_bad) abort(8'h04);
            else if (first) begin first <= 1'b0; init_tried <= 1'b0; lba0 <= lba; k <= K_CARD; end
            else k <= c_rd ? K_RWAIT : K_WROOM;
        K_CARD:                                                     // the card is up; the right stream state
            if (!init_seen) ;
            else if (!card_ok) begin
                if (init_tried && sd_ready && !req_init) abort(8'h04);
                else if (!init_tried && sd_ready) begin req_init <= 1'b1; init_tried <= 1'b1; end
            end
            else if (c_rd && rvalid && hit) begin
                k <= K_RWAIT;
            end
            else if (sd_rd_open || sd_wr_open) begin after_stop_wr <= c_wr; k <= K_RSTOP; end
            else if (c_rd) k <= K_ROPEN;
            else begin whead <= 6'd0; wtail <= 6'd0; wr_started <= 1'b0; wr_fail <= 1'b0; flush <= 1'b0;
                       rvalid <= 1'b0; k <= K_WROOM; end
        K_RSTOP: if (sd_ready && !req_stop) begin
            if (sd_rd_open || sd_wr_open) req_stop <= 1'b1;
            else begin rvalid <= 1'b0; k <= K_CARD; end
        end
        K_ROPEN: if (sd_ready && !req_rd) begin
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
        K_WSTOP: if (sd_ready && !req_stop) begin
            if (sd_wr_open) req_stop <= 1'b1;
            else begin finish; raise = 1'b1; end
        end
        default: k <= K_IDLE;
        endcase
        // the write stream: opened once the command's first sector is in
        if (c_wr && !wr_started && wfill != 6'd0 && sd_ready && !sd_rd_open && !sd_wr_open && !req_wr) begin
            req_wr <= 1'b1; req_lba <= m_base + lba0;
            wr_started <= 1'b1;
        end

        // ---- command start (BSY clear; a command during DRQ abandons that transfer)
        if (cmd_go) begin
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
        if (wr_dh)   begin drive_select <= io_writedata[20]; lba_mode <= io_writedata[22]; head <= io_writedata[19:16]; end

        // ---- device control (3F6h): nIEN, software reset
        if (ide_3f6_write) begin nien <= ide_3f6_writedata[1]; srst <= ide_3f6_writedata[2]; end
        if (srst_go) begin
            st_bsy <= 1'b1; st_drdy <= 1'b0; st_err <= 1'b0; st_drq <= 1'b0; error_reg <= 8'h01;
            nien <= 1'b0; lba_mode <= 1'b0; mult <= 5'd0; cur_cmd <= 8'd0; k <= K_IDLE; idmode <= 1'b0;
            flush <= 1'b1; rvalid <= 1'b0; rhead <= rtail; whead <= wtail;
        end else if (srst_end) begin
            st_bsy <= 1'b0; st_drdy <= 1'b1;
            sector_count <= 8'd1; sector <= 8'd1; cylinder <= 16'd0; head <= 4'd0; drive_select <= 1'b0;
        end

        // ---- IRQ 14
        if (srst_go) irq <= 1'b0;
        else if (raise && !nien) irq <= 1'b1;
        else if (lower) irq <= 1'b0;
    end
end

endmodule
