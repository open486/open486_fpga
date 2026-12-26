// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Floppy disk controller (define FDC, needs FLOPPY; docs/FLOPPY.md "Option B"): an 82077AA as software sees it, one drive
// (A:) whose disk is the image chosen in the disc menu / Setup. Ports 3F0h-3F5h and 3F7h, IRQ 6, DMA channel 2.
//
// Registers: 3F2h DOR, 3F3h TDR, 3F4h MSR (read) / DSR (write), 3F5h data, 3F7h DIR (read: bit 7 disk change) / CCR
// (write). 3F0h / 3F1h read FFh (AT mode).
// Commands: SPECIFY, SENSE DRIVE STATUS, RECALIBRATE, SENSE INTERRUPT, SEEK, READ DATA / DELETED / TRACK, WRITE DATA /
// DELETED, READ ID, FORMAT TRACK, VERIFY, VERSION, DUMPREG, PERPENDICULAR, CONFIGURE (implied seek, polling), LOCK. The rest:
// invalid (80h). DMA, or programmed I/O a byte at a time (SPECIFY's ND bit).
// The disk: 512-byte sectors, MFM, at the data rate its format has (a wrong one finds no address mark, so software that
// tries the rates finds the format). Sectors move a whole block at a time through ide_sd's sector buffer (bx_*, bf_*).
// The image's geometry and extents are read from the disc table once for each disk put in (tb_*; not while the menu is
// using the table).
module fdc #(
    parameter integer CLK_HZ = 100_000_000,
    parameter integer US     = CLK_HZ / 1_000_000      // clocks per microsecond (tests: 1)
)(
    input               clk,
    input               rst_n,

    input       [2:0]   a,                      // port 3F0h + a
    input               wr,                     // one clock
    input               rd,                     // the first clock of a read; rdata from the next one on
    input       [7:0]   wdata,
    output reg  [7:0]   rdata,
    output              irq,

    output reg          dreq,                   // DMA channel 2
    input               dack,                   // one clock: dma_rd taken from memory / dma_wd taken
    input               dtc,                    // ... with dack: the channel's last byte
    input       [7:0]   dma_rd,
    output      [7:0]   dma_wd,

    // the disk in the drive (ide_sd) and its slot in the disc table
    input               f_ok,                   // the table is complete
    input               f_pres,
    input       [4:0]   f_idx,
    input               f_ins,                  // a pulse: another disk, or none
    input               tb_busy,                // the menu has the table's port
    output              tb_rd,                  // this port wants it
    output      [9:0]   tb_a,                   // { slot, dword }
    input       [31:0]  tb_q,                   // two clocks after tb_a

    // one card block (ide_sd): a pulse of bx_go; bx_done with bx_err
    output reg          bx_go,
    output reg          bx_dir,                 // 1: buffer -> card
    output reg  [31:0]  bx_lba,
    input               bx_done,
    input               bx_err,
    // ... its buffer: 128 dwords, read data two clocks after bf_a
    output              bf_use,                 // the buffer's port is ours
    output      [6:0]   bf_a,
    output              bf_we,
    output      [31:0]  bf_wd,
    input       [31:0]  bf_q
);

// ---------------------------------------------------------------- the disk
reg  [7:0]  g_cyl;
reg  [1:0]  g_heads;
reg  [5:0]  g_spt;
reg         g_wp, g_bad, g_v;                   // g_v: the registers and extents are this disk's
reg  [3:0]  g_nx;
(* ram_style = "distributed" *) reg [47:0] xt [0:7];   // { first image block (16), first card block (32) }
reg  [15:0] xi [0:7];                           // (the image blocks as they are read: dwords 19-22, before 23-30)
reg  [4:0]  tl_w;
reg  [1:0]  tl_p;
reg         tl_on;
assign tb_rd = tl_on;
assign tb_a  = { f_idx, tl_w };
wire        disk = f_pres && g_v && !g_bad;
wire [2:0]  tl_x = tl_w[2:0] + 3'd1;            // dwords 23-30 -> extents 0-7
always @(posedge clk) begin
    if (!rst_n || f_ins || !f_ok || !f_pres) begin tl_on <= 1'b0; g_v <= 1'b0; tl_w <= 5'd16; tl_p <= 2'd0; end
    else if (!g_v) begin
        if (tb_busy) begin tl_on <= 1'b0; tl_w <= 5'd16; tl_p <= 2'd0; end
        else if (!tl_on) tl_on <= 1'b1;
        else begin
            tl_p <= tl_p + 2'd1;
            if (tl_p == 2'd3) begin
                tl_w <= tl_w + 5'd1;
                case (tl_w)
                5'd16: begin g_wp <= tb_q[26]; g_bad <= tb_q[24]; g_nx <= tb_q[3:0]; end
                5'd18: begin g_cyl <= tb_q[7:0]; g_heads <= tb_q[17:16]; g_spt <= tb_q[29:24]; end
                default: ;
                endcase
                if (tl_w == 5'd30) begin g_v <= 1'b1; tl_on <= 1'b0; end
            end
        end
    end
    if (tl_on && tl_p == 2'd3) begin
        if (tl_w >= 5'd19 && tl_w <= 5'd22) begin
            xi[{ tl_w[1:0] + 2'd1, 1'b0 }] <= tb_q[15:0]; xi[{ tl_w[1:0] + 2'd1, 1'b1 }] <= tb_q[31:16];
        end
        if (tl_w >= 5'd23 && tl_w <= 5'd30) xt[tl_x] <= { xi[tl_x], tb_q };
    end
end
// the format's data rate: 2.88 MB 1 Mbit/s, 1.2 MB and up 500 kbit/s, the double density ones 250 or 300
wire        rate_ok_c = g_spt >= 6'd30 ? rate == 2'd3 : g_spt >= 6'd15 ? rate == 2'd0 : (rate == 2'd1 || rate == 2'd2);
reg         rate_ok;
always @(posedge clk) rate_ok <= rate_ok_c;

// ---------------------------------------------------------------- registers
reg  [7:0]  dor;
reg  [1:0]  tdr, rate;
reg         chg;                                // disk change: until a step with a disk in the drive
reg  [7:0]  pcn [0:3];
reg         poll_n, eis, lock;                  // CONFIGURE: polling off, implied seek; LOCK
reg  [3:0]  fthr;
reg  [7:0]  pretrk, srt_hut;
reg  [6:0]  hlt;
reg         nd;                                 // SPECIFY: programmed I/O
reg  [6:0]  perp;
reg         irq_r;
assign irq = irq_r && dor[3];
wire        rst = !dor[2];                      // (DSR bit 7: a pulse, sw_rst)
reg         sw_rst;

// ---------------------------------------------------------------- the command
localparam [4:0] F_IDLE = 5'd0, F_PAR = 5'd1, F_EXEC = 5'd2, F_WAIT = 5'd3, F_RES = 5'd4, F_CHK = 5'd5, F_LBA = 5'd6,
                 F_LB2 = 5'd7, F_XT = 5'd8, F_XT1 = 5'd9, F_XT2 = 5'd10, F_CARD = 5'd11, F_XFER = 5'd12, F_NEXT = 5'd13,
                 F_FILL = 5'd14, F_FID = 5'd15, F_RST = 5'd16, F_SEEK = 5'd17, F_FMT = 5'd18, F_END = 5'd19, F_BUF = 5'd20, F_LB3 = 5'd21,
                 F_CHK2 = 5'd22;
reg  [4:0]  st, st_n;                           // st_n: after F_WAIT
reg  [4:0]  cmd;
reg         mt, mfm, sk;
reg  [7:0]  p [0:7];                            // parameters, then results
reg  [3:0]  n_p, i_p;                           // how many, the next one
reg  [16:0] tmr;                                // F_WAIT: microseconds
reg  [7:0]  usc;
wire        us_t = usc == 8'd0;
reg  [3:0]  rst_n4;                             // SENSE INTERRUPTs left after a reset (4 drives)
reg         si_v;                               // a seek's end to be reported
reg  [7:0]  si_st0;
reg  [3:0]  seeking;
reg  [7:0]  st1, st2;
reg         st0_at;                             // abnormal termination
reg         hd;
reg  [1:0]  us;
reg  [7:0]  c_c, c_r, c_eot;                    // the sector under way
reg         c_h;
reg         wr_op, vfy, fmt, rdt, del;
reg  [7:0]  cnt;                                // FORMAT: sectors; VERIFY with EC: sectors
reg  [5:0]  id_r;                               // READ ID: the sector under the head
reg         tc_seen;
reg  [9:0]  bcnt;                               // the byte within the sector
reg  [31:0] sh;                                 // a dword of the buffer
reg  [1:0]  bph;
reg  [7:0]  io_b;                               // programmed I/O: the byte
reg         io_rq;                              // ... wanted from / ready for the CPU
reg  [13:0] m1;
reg  [15:0] blk;
reg  [3:0]  xn;
reg  [47:0] xq;
reg         f_we;
reg  [6:0]  f_a;
reg  [31:0] f_wd;
wire        r_w = (st == F_RES || (st == F_XFER && !wr_op) );     // DIO: to the CPU
wire        pio = nd && (st == F_XFER || st == F_FID) && io_rq;
wire [7:0]  msr = { st == F_IDLE || st == F_PAR || st == F_RES || pio, r_w, nd && (st == F_XFER || st == F_FID),
                    st != F_IDLE && st != F_SEEK && st != F_RST, seeking } & { 8{!rst && st != F_RST} };
wire        d_rd = rd && a == 3'd5 && msr[7] && msr[6];
wire        d_wr = wr && a == 3'd5 && msr[7] && !msr[6];
wire        cur_drv = us == 2'd0;
wire [7:0]  trk = pcn[us];
assign bf_use = st == F_CARD || st == F_XFER || st == F_FILL || st == F_BUF || st == F_NEXT || f_we;
assign bf_a   = f_a;
assign bf_we  = f_we;
assign bf_wd  = f_wd;
assign dma_wd = sh[7:0];
wire        got = nd ? (wr_op || st == F_FID ? d_wr : d_rd) : dack;    // a byte moved
wire [7:0]  gb  = nd ? wdata : dma_rd;
wire        gtc = !nd && dtc;
// the number of parameter bytes; 15: an invalid command
reg  [3:0]  np;
always @* case (wdata[4:0])
    5'h02, 5'h05, 5'h06, 5'h09, 5'h0C, 5'h16: np = 4'd8;
    5'h03, 5'h0F: np = 4'd2;
    5'h04, 5'h07, 5'h0A, 5'h12: np = 4'd1;
    5'h0D: np = 4'd5;
    5'h13: np = 4'd3;
    5'h08, 5'h0E, 5'h10, 5'h14: np = 4'd0;
    default: np = 4'd15;
endcase
wire        last_s = c_r == c_eot;

integer i;
task fin(input at, input [7:0] s1, input [7:0] s2);              // to the result phase of a data command
    begin st0_at <= at; st1 <= st1 | s1; st2 <= st2 | s2; st <= F_END; end
endtask
task go_wait(input [16:0] t, input [4:0] n); begin tmr <= t; st_n <= n; st <= F_WAIT; end endtask
task res1(input [7:0] v); begin p[0] <= v; n_p <= 4'd1; i_p <= 4'd0; st <= F_RES; end endtask

always @(posedge clk) begin
    usc <= us_t ? US - 1 : usc - 8'd1;
    sw_rst <= 1'b0; bx_go <= 1'b0; f_we <= 1'b0;
    if (f_we) f_a <= f_a + 7'd1;
    if (rd) case (a)
        3'd2: rdata <= dor;
        3'd3: rdata <= { 6'b111111, tdr };
        3'd4: rdata <= msr;
        3'd5: rdata <= st == F_RES ? p[i_p[2:0]] : io_b;
        3'd7: rdata <= { chg || !disk, 7'h7F };
        default: rdata <= 8'hFF;
    endcase
    if (!rst_n) begin
        dor <= 8'h00; tdr <= 2'd0; rate <= 2'd2; chg <= 1'b1; lock <= 1'b0; irq_r <= 1'b0; dreq <= 1'b0;
        st <= F_RST; rst_n4 <= 4'd0; si_v <= 1'b0; seeking <= 4'd0; usc <= 8'd0; io_rq <= 1'b0;
        poll_n <= 1'b0; eis <= 1'b0; fthr <= 4'd0; pretrk <= 8'd0; srt_hut <= 8'd0; hlt <= 7'd0; nd <= 1'b0; perp <= 7'd0;
        id_r <= 6'd1;
        for (i = 0; i < 4; i = i + 1) pcn[i] <= 8'd0;
    end else begin
        // ---- the ports that work at any time
        if (wr) case (a)
            3'd2: dor <= wdata;
            3'd3: tdr <= wdata[1:0];
            3'd4: begin rate <= wdata[1:0]; if (wdata[7]) sw_rst <= 1'b1; end
            3'd7: rate <= wdata[1:0];
            default: ;
        endcase

        case (st)
        F_IDLE: if (d_wr) begin
            cmd <= wdata[4:0]; mt <= wdata[7]; mfm <= wdata[6]; sk <= wdata[5]; i_p <= 4'd0; n_p <= np;
            irq_r <= irq_r && wdata[4:0] == 5'h08;
            st1 <= 8'd0; st2 <= 8'd0; st0_at <= 1'b0;
            st <= np == 4'd15 ? F_EXEC : np == 4'd0 ? F_EXEC : F_PAR;
        end
        F_PAR: if (d_wr) begin
            p[i_p[2:0]] <= wdata; i_p <= i_p + 4'd1;
            if (i_p + 4'd1 == n_p) st <= F_EXEC;
        end
        F_EXEC: begin
            us <= p[0][1:0]; hd <= p[0][2];
            wr_op <= cmd == 5'h05 || cmd == 5'h09 || cmd == 5'h0D; vfy <= cmd == 5'h16; fmt <= cmd == 5'h0D; rdt <= cmd == 5'h02;
            del <= cmd == 5'h0C;
            c_c <= p[1]; c_h <= p[2][0]; c_r <= cmd == 5'h02 ? 8'd1 : p[3]; c_eot <= p[5]; cnt <= cmd == 5'h0D ? p[2] : p[7];
            tc_seen <= 1'b0; bcnt <= 10'd0; io_rq <= 1'b0; bph <= 2'd0;
            case (n_p == 4'd15 ? 5'h1F : cmd)
            5'h03: begin srt_hut <= p[0]; hlt <= p[1][7:1]; nd <= p[1][0]; st <= F_IDLE; end
            5'h04: res1({ 1'b0, disk && p[0][1:0] == 2'd0 && g_wp, 1'b1, p[0][1:0] == 2'd0 && pcn[0] == 8'd0, 1'b1, p[0][2:0] });
            5'h07: begin seeking[p[0][1:0]] <= 1'b1; go_wait(17'd500, F_SEEK); end
            5'h0F: begin seeking[p[0][1:0]] <= 1'b1; go_wait(17'd500, F_SEEK); end
            5'h08:
                if (rst_n4 != 4'd0) begin
                    p[0] <= { 6'b110000, 2'd0 - rst_n4[1:0] }; p[1] <= pcn[2'd0 - rst_n4[1:0]];
                    rst_n4 <= rst_n4 - 4'd1; irq_r <= 1'b0; n_p <= 4'd2; i_p <= 4'd0; st <= F_RES;
                end else if (si_v) begin
                    p[0] <= si_st0; p[1] <= pcn[si_st0[1:0]]; si_v <= 1'b0; irq_r <= 1'b0; n_p <= 4'd2; i_p <= 4'd0; st <= F_RES;
                end else res1(8'h80);
            5'h0E: begin
                p[0] <= pcn[0]; p[1] <= pcn[1]; p[2] <= pcn[2]; p[3] <= pcn[3]; p[4] <= srt_hut; p[5] <= { hlt, nd };
                p[6] <= c_eot; p[7] <= { lock, perp }; n_p <= 4'd10; i_p <= 4'd0; st <= F_RES;
            end
            5'h10: res1(8'h90);
            5'h12: begin perp <= p[0][7] ? { 1'b0, p[0][5:0] } : { 1'b0, perp[5:2], p[0][1:0] }; st <= F_IDLE; end
            5'h13: begin eis <= p[1][6]; poll_n <= p[1][4]; fthr <= p[1][3:0]; pretrk <= p[2]; st <= F_IDLE; end
            5'h14: begin lock <= mt; res1({ 3'd0, mt, 4'd0 }); end
            5'h0A: go_wait(17'd200, F_CHK);
            5'h02, 5'h05, 5'h06, 5'h09, 5'h0C, 5'h0D, 5'h16: go_wait(17'd100, F_CHK);
            default: res1(8'h80);
            endcase
        end
        F_WAIT: if (us_t) begin tmr <= tmr - 17'd1; if (tmr == 17'd0) st <= st_n; end

        // ---- RECALIBRATE / SEEK: one interrupt at the end
        F_SEEK: begin
            seeking <= 4'd0; irq_r <= 1'b1; si_v <= 1'b1; st <= F_IDLE;
            si_st0 <= (cmd == 5'h07 && !cur_drv) ? { 6'b011100, us } : { 5'b00100, cmd == 5'h0F && hd, us };
            pcn[us] <= cmd == 5'h07 ? 8'd0 : p[1];
            if (cur_drv && disk && (cmd == 5'h07 || p[1] != pcn[0] )) chg <= 1'b0;
        end

        // ---- the data commands
        F_CHK:                                          // the drive, the disk, its rate, write protection
            if (cur_drv && f_pres && f_ok && !g_v) ;    // (the menu is open: its table is not read yet)
            else if (!cur_drv || !disk || !mfm || !rate_ok || trk >= g_cyl || (hd && g_heads != 2'd2)) fin(1'b1, 8'h01, 8'h00);
            else if (cmd == 5'h0A) begin
                c_c <= trk; c_h <= hd; c_r <= { 2'd0, id_r }; id_r <= id_r >= g_spt ? 6'd1 : id_r + 6'd1; fin(1'b0, 8'h00, 8'h00);
            end
            else if (wr_op && g_wp) fin(1'b1, 8'h02, 8'h00);
            else begin
                if (eis && !fmt) pcn[0] <= c_c;
                if (fmt) st <= cnt == 8'd0 ? F_END : F_FID; else st <= F_CHK2;
                if (eis && !fmt && c_c != trk && c_c < g_cyl) chg <= 1'b0;
            end
        F_CHK2:                                         // the sector's ID
            if (c_c != trk) fin(1'b1, 8'h04, c_c == 8'hFF ? 8'h02 : 8'h10);
            else if (c_c >= g_cyl) fin(1'b1, 8'h01, 8'h00);
            else if (c_h != hd || c_r == 8'd0 || c_r > { 2'd0, g_spt } || (!fmt && p[4] != 8'd2)) fin(1'b1, 8'h04, 8'h00);
            else if (vfy) st <= F_NEXT;
            else if (del && sk) st <= F_NEXT;           // (READ DELETED with SK: ordinary sectors are skipped)
            else st <= F_LBA;
        // image block = (C x heads + H) x sectors + R - 1, then its extent, then the card block
        F_LBA: begin m1 <= (g_heads == 2'd2 ? { c_c[6:0], hd } : { 1'b0, c_c[6:0] }) * g_spt; st <= F_LB2; end
        F_LB2: begin blk <= { 2'd0, m1 } + { 8'd0, c_r }; xn <= g_nx; st <= F_LB3; end
        F_LB3: begin blk <= blk - 16'd1; st <= F_XT; end
        F_XT: begin
            xn <= xn - 4'd1; xq <= xt[xn[2:0] - 3'd1];
            if (xn == 4'd0) fin(1'b1, 8'h20, 8'h20); else st <= F_XT1;
        end
        F_XT1: if (xq[47:32] > blk) st <= F_XT; else begin blk <= blk - xq[47:32]; st <= F_XT2; end
        F_XT2: begin
            bx_lba <= xq[31:0] + { 16'd0, blk }; bcnt <= 10'd0; f_a <= 7'd0; bph <= 2'd0; io_rq <= 1'b0;
            if (fmt) st <= F_FILL;
            else if (wr_op) st <= F_XFER;
            else begin bx_go <= 1'b1; bx_dir <= 1'b0; st <= F_CARD; end
        end
        F_CARD: if (bx_done) begin
            f_a <= 7'd0; bph <= 2'd0; bcnt <= 10'd0;
            if (bx_err) fin(1'b1, 8'h20, 8'h20);
            else if (wr_op) st <= F_NEXT;
            else st <= F_BUF;
        end
        F_BUF: begin                                    // a read: the next dword of the buffer (f_a -> bf_q: two clocks)
            bph <= bph + 2'd1;
            if (bph == 2'd3) begin sh <= bf_q; st <= F_XFER; end
        end
        F_XFER:                                         // a byte with each request
            if (tc_seen && !wr_op) st <= F_NEXT;
            else if (tc_seen) begin                     // a write cut short: zeros to the sector's end
                sh <= { 8'd0, sh[31:8] }; bcnt <= bcnt + 10'd1;
                if (bcnt[1:0] == 2'd3) begin f_we <= 1'b1; f_wd <= { 8'd0, sh[31:8] }; end
                if (bcnt == 10'd511) st <= F_FMT;
            end else if (got) begin
                dreq <= 1'b0; io_rq <= 1'b0; if (nd) irq_r <= 1'b0; bcnt <= bcnt + 10'd1;
                if (gtc) tc_seen <= 1'b1;
                sh <= { wr_op ? gb : 8'd0, sh[31:8] };
                if (bcnt[1:0] == 2'd3) begin
                    if (wr_op) begin f_we <= 1'b1; f_wd <= { gb, sh[31:8] }; end
                    else begin f_a <= f_a + 7'd1; bph <= 2'd0; if (bcnt != 10'd511) st <= F_BUF; end
                end
                if (bcnt == 10'd511) st <= wr_op ? F_FMT : F_NEXT;
            end else if (nd) begin io_rq <= 1'b1; io_b <= sh[7:0]; if (!io_rq) irq_r <= 1'b1; end
            else dreq <= 1'b1;
        F_FMT: if (!f_we) begin bx_go <= 1'b1; bx_dir <= 1'b1; st <= F_CARD; end       // the buffer to the card
        // the sector is done: the next one, or the end (the result's C H R N are the next sector's)
        F_NEXT:
            if (fmt) begin
                cnt <= cnt - 8'd1; bcnt <= 10'd0; bph <= 2'd0;
                if (cnt == 8'd1 || tc_seen) fin(1'b0, 8'h00, 8'h00); else st <= F_FID;
            end else begin
                if (del) st2[6] <= 1'b1;                // (an ordinary data mark where a deleted one was asked for)
                if (vfy && p[0][7]) cnt <= cnt - 8'd1;
                if (last_s) begin
                    c_r <= 8'd1;
                    if (mt) begin c_h <= !c_h; if (c_h) c_c <= c_c + 8'd1; end else c_c <= c_c + 8'd1;
                end else c_r <= c_r + 8'd1;
                if (tc_seen || (del && !sk) || (vfy && p[0][7] && cnt == 8'd1)) fin(1'b0, 8'h00, 8'h00);
                else if (last_s && !(mt && !c_h && g_heads == 2'd2)) fin(!vfy, vfy ? 8'h00 : 8'h80, 8'h00);
                else begin if (last_s) hd <= !hd; st <= F_CHK2; end         // (ST0 has the last sector's head)
            end
        // FORMAT TRACK: four bytes (C H R N) per sector, then the sector filled
        F_FID:
            if (got) begin
                dreq <= 1'b0; io_rq <= 1'b0; if (nd) irq_r <= 1'b0; bph <= bph + 2'd1;
                if (gtc) tc_seen <= 1'b1;
                case (bph)
                2'd0: c_c <= gb; 2'd1: c_h <= gb[0]; 2'd2: c_r <= gb;
                default: if (gb != 8'd2) fin(1'b1, 8'h04, 8'h00); else st <= F_CHK2;
                endcase
            end else if (nd) begin io_rq <= 1'b1; if (!io_rq) irq_r <= 1'b1; end
            else dreq <= 1'b1;
        F_FILL: begin
            f_we <= 1'b1; f_wd <= { 4{ p[4] } }; bcnt <= bcnt + 10'd4;
            if (bcnt == 10'd508) st <= F_FMT;
        end
        F_END: begin
            p[0] <= { 1'b0, st0_at, 3'd0, hd, us }; p[1] <= st1; p[2] <= st2; p[3] <= c_c; p[4] <= { 7'd0, c_h }; p[5] <= c_r;
            p[6] <= 8'd2; n_p <= 4'd7; i_p <= 4'd0; irq_r <= 1'b1; dreq <= 1'b0; st <= F_RES;
        end
        F_RES: if (d_rd) begin
            i_p <= i_p + 4'd1; irq_r <= 1'b0;
            if (i_p == 4'd7) begin p[0] <= { 1'b0, eis, 1'b0, poll_n, fthr }; p[1] <= pretrk; end     // DUMPREG's 9th, 10th
            if (i_p + 4'd1 == n_p) st <= F_IDLE;
        end
        F_RST: if (!rst) go_wait(17'd100, F_RST + 5'd8);
        default: begin                                  // the reset's end: an interrupt, four SENSE INTERRUPTs
            st <= F_IDLE;
            if (!poll_n) begin rst_n4 <= 4'd4; irq_r <= 1'b1; end
        end
        endcase

        if (rst || sw_rst) begin
            st <= F_RST; irq_r <= 1'b0; dreq <= 1'b0; si_v <= 1'b0; rst_n4 <= 4'd0; seeking <= 4'd0; io_rq <= 1'b0; f_we <= 1'b0;
            if (!lock) begin poll_n <= 1'b0; eis <= 1'b0; fthr <= 4'd0; pretrk <= 8'd0; end
            for (i = 0; i < 4; i = i + 1) pcn[i] <= 8'd0;
        end
        if (f_ins) chg <= 1'b1;
    end
end
endmodule
