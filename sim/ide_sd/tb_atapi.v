// The CD-ROM drive in ide_sd (the primary channel's slave, docs/IDE_SD.md "CD-ROM drive") against
// sim/common/sd_card_model.v: the BIOS's port (extents, disc table, control, read-back, lock), the ATAPI signature,
// IDENTIFY PACKET DEVICE, every packet command of the table, the byte count limit, UNIT ATTENTION once after a change,
// READ(10) / READ(12) across extent boundaries (one splitting a 2048-byte sector) byte for byte, and the hard disk
// (the master) reading through the same ring and SD stream before and after. Expected values are written here from
// the specs (ATA/ATAPI-4, SFF-8020i, MMC), not taken from the reply ROM's generator.
// Prints "FAIL ..." lines and, at the end, "tb_atapi: PASS" or "tb_atapi: FAIL (n)".
`timescale 1ns/1ps
`ifndef NO_CD_AUDIO
`define CD_AUDIO                                         // (this file comes first: ide_sd.v sees it)
`endif
module tb;
reg clk = 0, rst_n = 0;
always #10 clk = ~clk;                                   // 50 MHz

wire sd_clk, sd_cmd;
wire [3:0] sd_dat;
pullup (sd_cmd); pullup (sd_dat[0]); pullup (sd_dat[1]); pullup (sd_dat[2]); pullup (sd_dat[3]);

reg         io_address = 0, io_read = 0, io_write = 0;
reg  [3:0]  io_byteenable = 0;
reg  [31:0] io_writedata = 0;
wire [31:0] io_readdata;
reg         f6_read = 0, f6_write = 0;
reg  [7:0]  f6_wd = 0;
wire [7:0]  f6_rd;
reg  [2:0]  mgmt_address = 0;
reg         mgmt_write = 0;
reg  [31:0] mgmt_writedata = 0;
reg         cp_write = 0, cp_read = 0, cp_a2 = 0, cp_a3 = 0;
reg  [31:0] cp_wd = 0;
wire [31:0] cp_rd;
wire        irq;
wire [15:0] stat_retries;
wire        stat_slow;
reg  [12:0] mn_ta = 0;
reg         mn_fd = 0;
wire        mf_ok, mf_present;
wire [7:0]  mf_cur;
wire [31:0] mn_tq;
reg         mn_ld = 0, mn_none = 0;
reg  [7:0]  mn_idx = 0;
wire        mn_ok, mn_present;
wire [7:0]  mn_cur;

`ifdef IOREG
// -DIOREG: the ports through pc_soc's avalon_wait1r (sys100 V3: the inputs registered, a read 3 clocks); the bus
// tasks then wait for waitrequest / readdatavalid as the CPU's I/O does
wire        d_a, d_rd, d_wr, w_wait, w_rv;
wire [3:0]  d_be;
wire [31:0] d_wd, d_q, w_q;
avalon_wait1r #(.DW(32), .AW(1)) wr1 (.clk(clk), .rst_n(rst_n),
    .m_read(io_read), .m_write(io_write), .m_address(io_address), .m_byteenable(io_byteenable), .m_writedata(io_writedata),
    .m_waitrequest(w_wait), .m_readdatavalid(w_rv), .m_readdata(w_q),
    .s_read(d_rd), .s_write(d_wr), .s_address(d_a), .s_byteenable(d_be), .s_writedata(d_wd), .s_readdata(d_q));
assign io_readdata = w_q;
`else
wire        d_a = io_address, d_rd = io_read, d_wr = io_write;
wire [3:0]  d_be = io_byteenable;
wire [31:0] d_wd = io_writedata;
wire [31:0] d_q;
assign io_readdata = d_q;
`endif
wire [15:0] cd_l, cd_r;
ide_sd #(.CLK_HZ(50_000_000), .SD_TO_RD(25'd400000), .SD_TO_BUSY(26'd800000), .AU_HZ(400_000)) dut (
    .clk(clk), .rst_n(rst_n), .irq(irq),
    .io_address(d_a), .io_byteenable(d_be), .io_read(d_rd), .io_readdata(d_q),
    .io_write(d_wr), .io_writedata(d_wd),
    .ide_3f6_read(f6_read), .ide_3f6_readdata(f6_rd), .ide_3f6_write(f6_write), .ide_3f6_writedata(f6_wd),
    .mgmt_address(mgmt_address), .mgmt_write(mgmt_write), .mgmt_writedata(mgmt_writedata),
    .cp_write(cp_write), .cp_read(cp_read), .cp_a2(cp_a2), .cp_a3(cp_a3), .cp_wd(cp_wd), .cp_rd(cp_rd),
    .mn_ta(mn_ta), .mn_tq(mn_tq), .mn_ld(mn_ld), .mn_none(mn_none), .mn_idx(mn_idx), .mn_ok(mn_ok),
    .mn_present(mn_present), .mn_cur(mn_cur), .mn_fd(mn_fd), .fx_go(1'b0), .fx_dir(1'b0), .fx_lba(32'd0), .fx_use(1'b0), .fx_we(1'b0), .fx_a(7'd0), .fx_wd(32'd0), .mf_ok(mf_ok), .mf_present(mf_present), .mf_cur(mf_cur),
    .stat_retries(stat_retries), .stat_slow(stat_slow), .cd_l(cd_l), .cd_r(cd_r),
    .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
);

localparam MB = 4 * 1024 * 1024;
sd_card_model #(.MEM_BYTES(MB), .VERBOSE(0)) card (.sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat));

// ---------------------------------------------------------------- the card: a disk pattern and three images
// image k, block b (512 bytes): dword 0 = { k, b[23:0] }, byte j >= 4 = (b * 7 + j * 13 + k * 29) & FFh
function [7:0] ipat(input integer k, input integer b, input integer j);
    reg [31:0] w;
    begin
        w = (k << 24) | (b & 24'hFFFFFF);
        ipat = (j < 4) ? w[j * 8 +: 8] : (b * 7 + j * 13 + k * 29) & 8'hFF;
    end
endfunction
function [7:0] dpat(input integer blk, input integer j);      // the hard disk's sectors
    dpat = (blk * 3 + j * 5 + 1) & 8'hFF;
endfunction
// extents { disc, first image block, card block, blocks }: disc 0 = 12 sectors (48 blocks) in 3 extents, the first
// boundary (block 9) splitting sector 2, the second (30) sector 7; disc 1 = 4 sectors in 1; disc 2 = 64 sectors in 5,
// one of them a single block
integer NE = 9;
integer ex_d [0:8], ex_i [0:8], ex_c [0:8], ex_n [0:8];
initial begin
    ex_d[0] = 0; ex_i[0] = 0;   ex_c[0] = 1000; ex_n[0] = 9;
    ex_d[1] = 0; ex_i[1] = 9;   ex_c[1] = 3000; ex_n[1] = 21;
    ex_d[2] = 0; ex_i[2] = 30;  ex_c[2] = 2000; ex_n[2] = 18;
    ex_d[3] = 1; ex_i[3] = 0;   ex_c[3] = 4000; ex_n[3] = 16;
    ex_d[4] = 2; ex_i[4] = 0;   ex_c[4] = 5000; ex_n[4] = 37;
    ex_d[5] = 2; ex_i[5] = 37;  ex_c[5] = 4500; ex_n[5] = 1;
    ex_d[6] = 2; ex_i[6] = 38;  ex_c[6] = 6000; ex_n[6] = 62;
    ex_d[7] = 2; ex_i[7] = 100; ex_c[7] = 5100; ex_n[7] = 100;
    ex_d[8] = 2; ex_i[8] = 200; ex_c[8] = 4600; ex_n[8] = 56;
end
integer dsz [0:2];                                       // disc sizes in 2048-byte sectors
initial begin dsz[0] = 12; dsz[1] = 4; dsz[2] = 64; end
integer e, b, j;
initial begin
    #1;
    for (b = 0; b < 900; b = b + 1) for (j = 0; j < 512; j = j + 1) card.mem[b * 512 + j] = dpat(b, j);
    for (e = 0; e < 9; e = e + 1)
        for (b = 0; b < ex_n[e]; b = b + 1) for (j = 0; j < 512; j = j + 1)
            card.mem[(ex_c[e] + b) * 512 + j] = ipat(ex_d[e], ex_i[e] + b, j);
    // section 16's track discs: image 3 (raw MODE1 + 2 audio tracks, 106 blocks: 0-49 at card 7000, 50-105 at
    // 7200), image 4 (raw MODE2 form 1 + 1 audio track, 42 blocks at 7400)
    for (b = 0; b < 106; b = b + 1) for (j = 0; j < 512; j = j + 1)
        card.mem[((b < 50) ? 7000 + b : 7200 + b - 50) * 512 + j] = ipat(3, b, j);
    for (b = 0; b < 42; b = b + 1) for (j = 0; j < 512; j = j + 1) card.mem[(7400 + b) * 512 + j] = ipat(4, b, j);
    // section 17b's cue disc (image 5, 81 blocks): as a .cue's files: a cooked data file (img 0-11 at card 7500),
    // three audio files of 5 sectors each ending mid-block (img 12-34 at 7520, 35-57 at 7560, 58-80: 58-69 at
    // 7700, 70-80 at 7650: the last file in two extents, out of order on the card)
    for (b = 0; b < 81; b = b + 1) for (j = 0; j < 512; j = j + 1)
        card.mem[((b < 12) ? 7500 + b : (b < 35) ? 7520 + b - 12 : (b < 58) ? 7560 + b - 35 :
                  (b < 70) ? 7700 + b - 58 : 7650 + b - 70) * 512 + j] = ipat(5, b, j);
end

// ---------------------------------------------------------------- bus tasks (as pc_soc: reads last two clocks)
integer fails = 0;
task fail(input [8*80-1:0] what); begin fails = fails + 1; $display("FAIL %0s (t=%0t)", what, $time); end endtask
task bus_rd(input a, input [3:0] be, output [31:0] d);
    begin
`ifdef IOREG
        @(negedge clk) begin io_address = a; io_byteenable = be; io_read = 1; end
        @(posedge clk); while (w_wait) @(posedge clk);
        @(negedge clk) io_read = 0;
        while (!w_rv) @(negedge clk);
        d = io_readdata;
`else
        @(negedge clk) begin io_address = a; io_byteenable = be; io_read = 1; end
        @(negedge clk) d = io_readdata;
        io_read = 0;
        @(negedge clk);
`endif
    end
endtask
task bus_wr(input a, input [3:0] be, input [31:0] d);
    begin
        @(negedge clk) begin io_address = a; io_byteenable = be; io_writedata = d; io_write = 1; end
        @(negedge clk) io_write = 0;
    end
endtask
task rg_wr(input [2:0] r, input [7:0] v);                     // 1F0h + r (r = 1-7)
    bus_wr(r[2], 4'd1 << r[1:0], { 24'd0, v } << (8 * r[1:0]));
endtask
task rg_rd(input [2:0] r, output [7:0] v);
    reg [31:0] d;
    begin bus_rd(r[2], 4'd1 << r[1:0], d); v = d >> (8 * r[1:0]); end
endtask
task data16(output [15:0] w);
    reg [31:0] d;
    begin bus_rd(1'b0, 4'b0011, d); w = d[15:0]; end
endtask
task data32(output [31:0] w);
    bus_rd(1'b0, 4'b1111, w);
endtask
task f6(input [7:0] v);
    begin @(negedge clk) begin f6_wd = v; f6_write = 1; end @(negedge clk) f6_write = 0; end
endtask
task cpw(input a3, input a2, input [31:0] d);                 // the BIOS's ports (8890h + 8 a3 + 4 a2)
    begin @(negedge clk) begin cp_a3 = a3; cp_a2 = a2; cp_wd = d; cp_write = 1; end @(negedge clk) cp_write = 0; end
endtask
task cpr(input a3, input a2, output [31:0] d);
    begin
        @(negedge clk) begin cp_a3 = a3; cp_a2 = a2; cp_read = 1; end
        @(negedge clk) begin cp_read = 0; d = cp_rd; end
        @(negedge clk);
    end
endtask
task mg(input [2:0] a, input [31:0] d);
    begin @(negedge clk) begin mgmt_address = a; mgmt_writedata = d; mgmt_write = 1; end @(negedge clk) mgmt_write = 0; end
endtask
// wait until BSY = 0 (alternate status), with a timeout
task wait_nbsy(output [7:0] st);
    integer n;
    begin
        repeat (4) @(negedge clk);                            // (the host's 400 ns after a command)
        n = 0; st = f6_rd;
        while (st[7] && n < 4000000) begin @(negedge clk); st = f6_rd; n = n + 1; end
        if (st[7]) fail("BSY timeout");
    end
endtask

// ---------------------------------------------------------------- the CD port: extents, disc table, control
task cd_ext(input integer idx, input integer img, input integer cardb);
    begin cpw(1, 0, idx * 2); cpw(1, 1, img); cpw(1, 1, cardb); end
endtask
// disc table entry (32 dwords): name (64 bytes), first extent, count, size, lead-out MSF, flags
task cd_disc(input integer d, input [8*64-1:0] name, input integer first, input integer cnt, input integer size,
             input integer flags);
    integer k, m, s, f, lo;
    reg [31:0] w;
    begin
        while (name != 0 && name[511:504] == 8'd0) name = name << 8;     // (a Verilog string is right-aligned)
        cpw(1, 0, 32'h10000 | (d * 32));
        for (k = 0; k < 16; k = k + 1) begin
            w = { name[8 * (64 - 4 * k - 4) +: 8], name[8 * (64 - 4 * k - 3) +: 8], name[8 * (64 - 4 * k - 2) +: 8],
                  name[8 * (64 - 4 * k - 1) +: 8] };
            cpw(1, 1, w);
        end
        cpw(1, 1, (flags << 24) | (cnt << 12) | first);
        cpw(1, 1, size);
        lo = size + 150; m = lo / 4500; s = (lo % 4500) / 75; f = lo % 75;
        cpw(1, 1, (m << 16) | (s << 8) | f);
        cpw(1, 1, 0); cpw(1, 1, 0); cpw(1, 1, 0);               // dwords 19-21: no tracks (as the BIOS writes it)
    end
endtask
// a disc's tracks: table dwords 18-21 (lead-out MSF, { first number, count, first pool entry }, image blocks,
// lead-out LBA) after cd_disc
task cd_tracks(input integer d, input integer tfirst, input integer tcnt, input integer tnum, input integer imgb,
               input integer lout);
    integer m, s, f, lo;
    begin
        cpw(1, 0, 32'h10000 | (d * 32 + 18));
        lo = lout + 150; m = lo / 4500; s = (lo % 4500) / 75; f = lo % 75;
        cpw(1, 1, (m << 16) | (s << 8) | f);
        cpw(1, 1, (tnum << 19) | (tcnt << 12) | tfirst);
        cpw(1, 1, imgb);
        cpw(1, 1, lout);
    end
endtask
// one track pool entry (region 3, 4 dwords): control, mode, start LBA, count, image byte / 16; the MSF from the start
task cd_trk(input integer e, input integer ctl, input integer mode, input integer start, input integer cnt,
            input integer img16);
    integer m, s, f, lo;
    begin
        cpw(1, 0, 32'h30000 | (e * 4));
        cpw(1, 1, (ctl << 28) | (mode << 26) | start);
        cpw(1, 1, cnt);
        cpw(1, 1, img16);
        lo = start + 150; m = lo / 4500; s = (lo % 4500) / 75; f = lo % 75;
        cpw(1, 1, (m << 16) | (s << 8) | f);
    end
endtask
task cd_ctl(input [31:0] v);                                  // control: on, load disc, no disc
    begin cpw(1, 0, 32'h20000); cpw(1, 1, v); repeat (8) @(negedge clk); end
endtask

// ---------------------------------------------------------------- ATAPI
reg  [7:0]  rb [0:262143];                                    // the data phase's bytes
integer     rn;                                               // ... how many
integer     nblk, blk [0:63];                                 // DRQ blocks and their byte counts
reg  [7:0]  fst, ferr, fsc;                                   // final status, error, interrupt reason
reg         firq;                                             // IRQ before the final status read
reg         use32 = 0;                                        // data in as dwords (a 2-byte tail as a word)
task sel_slave;  rg_wr(6, 8'hB0); endtask
task sel_master; rg_wr(6, 8'hE0); endtask
// one PACKET command: 12 bytes, byte count limit; data in collected into rb / rn, the DRQ blocks into blk / nblk
task packet(input [95:0] p, input [15:0] bcl);
    reg [7:0] st, ir, bl, bh;
    reg [15:0] w;
    reg [31:0] dw;
    integer k, n, guard;
    begin
        sel_slave;
        rg_wr(1, 8'h00); rg_wr(4, bcl[7:0]); rg_wr(5, bcl[15:8]);
        rg_wr(7, 8'hA0);
        wait_nbsy(st);
        rg_rd(2, ir);
        if (!st[3] || ir != 8'h01) begin fail("PACKET: no DRQ / interrupt reason 01 for the packet"); $display("  st %h ir %h", st, ir); end
        for (k = 0; k < 6; k = k + 1) bus_wr(1'b0, 4'b0011, { 16'd0, p[16 * k + 8 +: 8], p[16 * k +: 8] });
        rn = 0; nblk = 0; guard = 0;
        forever begin
            repeat (4) @(negedge clk);
            wait_nbsy(st);
            if (!st[3]) begin
                firq = irq;
                rg_rd(1, ferr); rg_rd(2, fsc); rg_rd(7, fst);
                disable packet;
            end
            if (!irq) fail("no IRQ for a DRQ block");
            rg_rd(2, ir); rg_rd(4, bl); rg_rd(5, bh);
            rg_rd(7, st);                                       // (clears the IRQ)
            n = { bh, bl };
            if (nblk < 64) blk[nblk] = n;
            nblk = nblk + 1;
            if (ir == 8'h02) begin
                k = 0;
                while (k < n) begin
                    if (use32 && k + 4 <= n) begin
                        data32(dw); rb[rn] = dw[7:0]; rb[rn + 1] = dw[15:8]; rb[rn + 2] = dw[23:16]; rb[rn + 3] = dw[31:24];
                        rn = rn + 4; k = k + 4;
                    end else begin
                        data16(w); rb[rn] = w[7:0]; if (k + 1 < n) rb[rn + 1] = w[15:8]; rn = rn + ((k + 1 < n) ? 2 : 1);
                        k = k + 2;
                    end
                end
            end else if (ir == 8'h00) for (k = 0; k < n; k = k + 2) bus_wr(1'b0, 4'b0011, 32'h0000A5A5);
            else begin fail("bad interrupt reason in a DRQ block"); disable packet; end
            guard = guard + 1;
            if (guard > 5000) begin fail("too many DRQ blocks"); disable packet; end
        end
    end
endtask
function [95:0] cdb(input [7:0] b0, b1, b2, b3, b4, b5, b6, b7, b8, b9, b10, b11);
    cdb = { b11, b10, b9, b8, b7, b6, b5, b4, b3, b2, b1, b0 };
endfunction
// the command ended good (status 50h, interrupt reason 03h, IRQ) / with CHECK CONDITION and this sense key
task ok(input [8*40-1:0] what);
    begin
        if (fst != 8'h50 || fsc != 8'h03 || !firq) begin fail(what); $display("  status %h ireason %h error %h irq %b", fst, fsc, ferr, firq); end
    end
endtask
task chk(input [3:0] key, input [8*40-1:0] what);
    begin
        if (fst != 8'h51 || fsc != 8'h03 || ferr[7:4] != key || !firq) begin
            fail(what); $display("  status %h ireason %h error %h (want key %h) irq %b", fst, fsc, ferr, key, firq);
        end
    end
endtask
task sense(input [3:0] key, input [7:0] asc, input [7:0] ascq, input [8*40-1:0] what);
    begin
        packet(cdb(8'h03, 0, 0, 0, 18, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
        if (rn != 18 || rb[0] != 8'h70 || rb[2][3:0] != key || rb[7] != 8'h0A || rb[12] != asc || rb[13] != ascq) begin
            fail(what); $display("  rn %0d sense %h/%h/%h", rn, rb[2], rb[12], rb[13]);
        end
        ok("REQUEST SENSE status");
    end
endtask
// READ(10) of disc d sectors [lba, lba + n) with byte count limit bcl: every byte against the image
task rd10(input integer d, input integer lba, input integer n, input [15:0] bcl, input [8*40-1:0] what);
    integer k, bad;
    begin
        packet(cdb(8'h28, 0, lba >> 24, lba >> 16, lba >> 8, lba, 0, n >> 8, n, 0, 0, 0), bcl);
        ok(what);
        bad = 0;
        if (rn != n * 2048) begin fail(what); $display("  %0d bytes, want %0d", rn, n * 2048); end
        else for (k = 0; k < rn; k = k + 1)
            if (rb[k] !== ipat(d, lba * 4 + k / 512, k % 512)) begin
                if (bad < 4) $display("  byte %0d (sector %0d block %0d): %h, want %h", k, lba + k / 2048, lba * 4 + k / 512,
                                      rb[k], ipat(d, lba * 4 + k / 512, k % 512));
                bad = bad + 1;
            end
        if (bad) fail(what);
    end
endtask
// READ(10) of a track disc (image k): sector s's 2048 bytes from image byte img16 * 16 + (s - start) * 2352 + hdr
// (cooked: 2048 per sector, hdr 0)
task rdt(input integer k, input integer lba, input integer n, input [15:0] bcl, input integer start, input integer img16,
         input integer mode, input [8*40-1:0] what);
    integer q, bad, o, ss, hdr;
    begin
        ss = (mode == 0) ? 2048 : 2352; hdr = (mode == 1) ? 16 : (mode == 2) ? 24 : 0;
        packet(cdb(8'h28, 0, lba >> 24, lba >> 16, lba >> 8, lba, 0, n >> 8, n, 0, 0, 0), bcl);
        ok(what);
        bad = 0;
        if (rn != n * 2048) begin fail(what); $display("  %0d bytes, want %0d", rn, n * 2048); end
        else for (q = 0; q < rn; q = q + 1) begin
            o = img16 * 16 + (lba + q / 2048 - start) * ss + hdr + q % 2048;
            if (rb[q] !== ipat(k, o / 512, o % 512)) begin
                if (bad < 4) $display("  byte %0d (sector %0d, image byte %0d): %h, want %h", q, lba + q / 2048, o, rb[q],
                                      ipat(k, o / 512, o % 512));
                bad = bad + 1;
            end
        end
        if (bad) fail(what);
    end
endtask
// READ TOC format 0 entry i of the reply in rb: control, track number, address (LBA or MSF dword)
task toce(input integer i, input [3:0] ctl, input [7:0] tno, input [31:0] adr, input [8*40-1:0] what);
    begin
        if (rb[4 + 8 * i + 1] != { 4'h1, ctl } || rb[4 + 8 * i + 2] != tno ||
            { rb[4 + 8 * i + 4], rb[4 + 8 * i + 5], rb[4 + 8 * i + 6], rb[4 + 8 * i + 7] } != adr) begin
            fail(what); $display("  entry %0d: %h %h %h%h%h%h (want %h %h %h)", i, rb[4 + 8 * i + 1], rb[4 + 8 * i + 2],
                                 rb[4 + 8 * i + 4], rb[4 + 8 * i + 5], rb[4 + 8 * i + 6], rb[4 + 8 * i + 7], { 4'h1, ctl }, tno, adr);
        end
    end
endtask
// the hard disk (master): READ SECTORS (LBA28) of n sectors at lba, against the card
task hd_read(input integer lba, input integer n, input [8*40-1:0] what);
    reg [7:0] st;
    reg [31:0] d;
    integer s, k, bad;
    begin
        bad = 0;
        sel_master;
        rg_wr(2, n); rg_wr(3, lba); rg_wr(4, lba >> 8); rg_wr(5, lba >> 16); rg_wr(6, 8'hE0 | ((lba >> 24) & 15));
        rg_wr(7, 8'h20);
        for (s = 0; s < n; s = s + 1) begin
            wait_nbsy(st);
            if (st != 8'h58 && st != 8'h5A) begin fail(what); $display("  status %h", st); disable hd_read; end
            rg_rd(7, st);
            for (k = 0; k < 512; k = k + 4) begin
                data32(d);
                if (d !== { dpat(lba + s, k + 3), dpat(lba + s, k + 2), dpat(lba + s, k + 1), dpat(lba + s, k) }) begin
                    if (bad == 0) $display("  sector %0d + %0d dword %0d: %h (t=%0t)", lba, s, k / 4, d, $time);
                    bad = bad + 1;
                end
            end
        end
        wait_nbsy(st);
        if (bad || st[0] || st[3]) begin fail(what); $display("  %0d bad dwords, status %h", bad, st); end
    end
endtask

// the ring: a CD READ's PIO never takes a block the stream has not filled (rhead is the block it reads)
always @(posedge clk) if (rst_n && dut.rd_cd && dut.c_data && dut.rcnt == 6'd0) fail("PIO read of a ring block not yet filled");
`ifdef CD_AUDIO
// ---------------------------------------------------------------- CD audio: the samples the output takes
reg  [31:0] smp [0:65535];
integer     ns = 0;
reg         cap = 0;
always @(posedge clk) begin
    cap <= dut.a_tick && dut.a_st == 3'd1 && !dut.u_hold && dut.f_nz && dut.f_lvl != 13'd0;
    if (cap) begin smp[ns % 65536] = { cd_r, cd_l }; ns = ns + 1; end
end
// disc 8 (image 3): audio track 1 = LBA 0-3 at image byte 0, a gap 4-5, audio track 2 = 6-10 at byte 9408
function [31:0] exp8(input integer lba, input integer i);
    integer o, q;
    begin
        if (lba < 4) o = lba * 2352 + 4 * i; else if (lba >= 6 && lba < 11) o = 9408 + (lba - 6) * 2352 + 4 * i; else o = -1;
        if (o < 0) exp8 = 0;
        else for (q = 0; q < 4; q = q + 1) exp8[8 * q +: 8] = ipat(3, (o + q) / 512, (o + q) % 512);
    end
endfunction
// disc 9 (image 5): track 1 data 0-2, a pregap 3-4 (in no file), audio tracks 2-4 = 5-9, 10-14, 15-19 at image
// blocks 12, 35, 58
function [31:0] exp9(input integer lba, input integer i);
    integer o, q;
    begin
        if (lba >= 5 && lba < 20) o = ((lba < 10) ? 12 : (lba < 15) ? 35 : 58) * 512 + ((lba - 5) % 5) * 2352 + 4 * i;
        else o = -1;
        if (o < 0) exp9 = 0;
        else for (q = 0; q < 4; q = q + 1) exp9[8 * q +: 8] = ipat(5, (o + q) / 512, (o + q) % 512);
    end
endfunction
integer pdisc = 8;                                            // play_chk's disc
// the samples since ns0 against LBAs [s, s + n): every one, in order
task play_chk(input integer ns0, input integer s, input integer n, input [8*40-1:0] what);
    integer q, bad;
    begin
        bad = 0;
        if (ns - ns0 != n * 588) begin fail(what); $display("  %0d samples, want %0d", ns - ns0, n * 588); end
        else for (q = 0; q < n * 588; q = q + 1)
            if (smp[(ns0 + q) % 65536] !== ((pdisc == 9) ? exp9(s + q / 588, q % 588) : exp8(s + q / 588, q % 588))) begin
                if (bad < 4) $display("  sample %0d (LBA %0d, %0d): %h, want %h", q, s + q / 588, q % 588,
                                      smp[(ns0 + q) % 65536], (pdisc == 9) ? exp9(s + q / 588, q % 588) : exp8(s + q / 588, q % 588));
                bad = bad + 1;
            end
        if (bad) fail(what);
    end
endtask
task au_wait(input integer max_ms);                           // until the play is no longer playing / paused
    integer g;
    begin
        g = 0;
        while ((dut.a_st == 3'd1 || dut.a_st == 3'd2) && g < max_ms * 50000) begin @(negedge clk); g = g + 1; end
        if (g >= max_ms * 50000) fail("audio: the play did not end");
    end
endtask
// disc 9: PLAY MSF [s, e) polled as CD Player does (READ SUB-CHANNEL, TEST UNIT READY), then every sample, 13h
task play9(input integer s, input integer e, input [8*48-1:0] what);
    integer x9, g, seen;
    begin
        packet(cdb(8'h47, 0, 0, (s + 150) / 4500, ((s + 150) % 4500) / 75, (s + 150) % 75,
                   (e + 150) / 4500, ((e + 150) % 4500) / 75, (e + 150) % 75, 0, 0, 0), 16'hFFFE); ok(what);
        x9 = ns;                                              // (the new play's samples come after its 8 blocks)
        g = 0; seen = 0;
        while (seen == 0 && g < 60) begin                     // CD Player's polls until it sees 13h (done)
            repeat (200000 + ($urandom % 400000)) @(negedge clk);
            subq(1);
            if (rb[1] == 8'h13) seen = 1;
            else if (rb[1] != 8'h11) begin fail(what); $display("  audio status %h while playing", rb[1]); seen = 2; end
            packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
            g = g + 1;
        end
        if (seen != 1) fail(what);
        play_chk(x9, s, e - s, what);
    end
endtask
// disc 9: READ(10) of the cooked data track: the image's bytes
task rd9(input integer lba, input integer n, input [8*40-1:0] what);
    integer q, bad;
    begin
        packet(cdb(8'h28, 0, 0, 0, 0, lba, 0, 0, n, 0, 0, 0), 16'hFFFE); ok(what);
        bad = 0;
        for (q = 0; q < n * 2048; q = q + 1) if (rb[q] !== ipat(5, (lba * 2048 + q) / 512, (lba * 2048 + q) % 512)) bad = bad + 1;
        if (rn != n * 2048 || bad) begin fail(what); $display("  %0d bytes, %0d bad", rn, bad); end
    end
endtask
task subq(input msf);                                         // READ SUB-CHANNEL, format 1 (into rb)
    packet(cdb(8'h42, msf ? 8'h02 : 8'h00, 8'h40, 1, 0, 0, 0, 0, 16, 0, 0, 0), 16'hFFFE);
endtask
// the hard disk: WRITE SECTORS (LBA28) of n sectors at lba, bytes (lba * 11 + j * 3 + 7)
task hd_write(input integer lba, input integer n, input [8*40-1:0] what);
    reg [7:0] st;
    integer s, q;
    begin
        sel_master;
        rg_wr(2, n); rg_wr(3, lba); rg_wr(4, lba >> 8); rg_wr(5, lba >> 16); rg_wr(6, 8'hE0 | ((lba >> 24) & 15));
        rg_wr(7, 8'h30);
        for (s = 0; s < n; s = s + 1) begin
            wait_nbsy(st);
            if (!st[3]) begin fail(what); $display("  no DRQ, status %h", st); disable hd_write; end
            for (q = 0; q < 512; q = q + 2)
                bus_wr(1'b0, 4'b0011, { 16'd0, 8'((lba + s) * 11 + (q + 1) * 3 + 7), 8'((lba + s) * 11 + q * 3 + 7) });
        end
        wait_nbsy(st); rg_rd(7, st);
        if (st[0] || st[3]) begin fail(what); $display("  status %h", st); end
    end
endtask
`endif
`ifdef FLOPPY
// ---------------------------------------------------------------- the floppy drive's blocks (docs/FLOPPY.md)
// 200 card blocks from 7800 on; block b's bytes come from its version (0: never written, as the card was filled)
localparam FB = 7800, FN = 200;
integer     fver [0:FN-1];
integer     fk, fq, fb1, fbad, f_ops = 0, f_play = 0, f_kind [0:3];
reg  [31:0] fd32, fst32;
reg         f_go = 0, f_run = 0, f_bad = 0;
always @(negedge clk) if (f_bad) card.badrd = card.nrd + 1;       // (every block sent is spoilt)
function [7:0] fpat(input integer b, input integer ver, input integer j);
    fpat = (b * 17 + ver * 101 + j * 7 + (j >> 8) * 3) & 8'hFF;
endfunction
initial begin
    for (fk = 0; fk < 4; fk = fk + 1) f_kind[fk] = 0;
    #2; for (fk = 0; fk < FN; fk = fk + 1) begin
        fver[fk] = 0; for (fq = 0; fq < 512; fq = fq + 1) card.mem[(FB + fk) * 512 + fq] = fpat(fk, 0, fq);
    end
end
always @(posedge clk) if (rst_n && dut.au == 5'd19 && dut.sd_ready && !dut.sd_rd_open && !dut.sd_wr_open) begin
    f_kind[dut.au_kind] = f_kind[dut.au_kind] + 1; if (dut.a_st == 3'd1) f_play = f_play + 1;
end
task fd_cmd(input [31:0] cblk, input [31:0] c);               // one block, polled
    integer g;
    begin
        cpw(1, 0, 32'h50000); cpw(1, 1, cblk); cpw(1, 1, c);
        cpw(1, 0, 32'h50000); g = 0; fst32 = 32'h80000000;
        while (fst32[31] && g < 400000) begin cpr(1, 1, fst32); g = g + 1; end
        if (fst32[31]) fail("18 floppy: busy for ever");
        f_ops = f_ops + 1;
    end
endtask
task fd_rdblk(input integer b);
    begin
        fd_cmd(FB + b, 1);
        if (fst32[30]) fail("18 floppy read: error");
        cpw(1, 0, 32'h40000); fbad = 0;
        for (fq = 0; fq < 512; fq = fq + 4) begin
            cpr(1, 1, fd32);
            if (fd32 !== { fpat(b, fver[b], fq + 3), fpat(b, fver[b], fq + 2), fpat(b, fver[b], fq + 1), fpat(b, fver[b], fq) }) fbad = fbad + 1;
        end
        if (fbad) begin fail("18 floppy read: data"); $display("  block %0d version %0d: %0d bad dwords", b, fver[b], fbad); end
    end
endtask
task fd_wrblk(input integer b);
    begin
        fver[b] = fver[b] + 1; cpw(1, 0, 32'h40000);
        for (fq = 0; fq < 512; fq = fq + 4)
            cpw(1, 1, { fpat(b, fver[b], fq + 3), fpat(b, fver[b], fq + 2), fpat(b, fver[b], fq + 1), fpat(b, fver[b], fq) });
        fd_cmd(FB + b, 2);
        if (fst32[30]) fail("18 floppy write: error");
    end
endtask
always @(posedge f_go) begin                                  // blocks at random moments while the test does other things
    f_run = 1;
    while (f_go) begin
        fb1 = $urandom % FN;
        if ($urandom % 3 == 0) fd_wrblk(fb1); else fd_rdblk(fb1);
        repeat ($urandom % 8000) @(negedge clk);
    end
    f_run = 0;
end
task f_stop; begin f_go = 0; while (f_run) @(negedge clk); repeat (4) @(negedge clk); end endtask
`endif
// ---------------------------------------------------------------- the tests
reg [31:0] d32, d32b;
reg [7:0]  v, v2, v3, v4;
reg [15:0] w16;
integer    k, x, n, bad;
initial begin
    repeat (5) @(negedge clk);
    rst_n = 1;
    // the hard disk's geometry, as boot_config writes it (4 / 16 / 63)
    mg(1, 4); mg(2, 16); mg(3, 63); mg(4, 1008); mg(5, 4032); mg(6, 0);
    repeat (20) @(negedge clk);

`ifndef ONLY18
    // ---- 1: drive off (the reset state): the slave as before - status 00h, cylinder FFFFh
    sel_slave; rg_rd(7, v); rg_rd(4, v2); rg_rd(5, v3);
    if (v != 8'h00 || v2 != 8'hFF || v3 != 8'hFF) begin fail("1 drive off: the slave is not absent"); $display("  %h %h %h", v, v2, v3); end
    cpr(1, 0, d32);
    if (d32[7:0] != 8'd32 || d32[15:8] != 8'd10 || d32[31:30] != 2'b00 || d32[23:16] != 8'hFF)
        begin fail("1 CD port status after reset"); $display("  %h", d32); end

    // ---- 2: the port: extents and disc table written and read back
    for (e = 0; e < NE; e = e + 1) cd_ext(e, ex_i[e], ex_c[e]);
    cd_disc(0, "Disc Zero (3 extents)", 0, 3, 12, 0);
    cd_disc(1, "Disc One - a name of 64 characters, the longest the table holds.", 3, 1, 4, 2);
    cd_disc(2, "Disc Two (5 extents)", 4, 5, 64, 0);
    cd_disc(3, "Too fragmented", 0, 0, 0, 1);
    cpw(1, 0, 0);
    for (e = 0; e < NE; e = e + 1) begin
        cpr(1, 1, d32); if (d32 != ex_i[e]) begin fail("2 extent read-back (image block)"); $display("  %0d: %h", e, d32); end
        cpr(1, 1, d32); if (d32 != ex_c[e]) begin fail("2 extent read-back (card block)"); $display("  %0d: %h", e, d32); end
    end
    cpw(1, 0, 32'h10000 | (2 * 32));
    cpr(1, 1, d32); if (d32 != "csiD") begin fail("2 disc table read-back (name)"); $display("  %h", d32); end
    cpw(1, 0, 32'h10000 | (1 * 32 + 15));                   // a 64-character name's last dword, then its fields
    cpr(1, 1, d32); if (d32 != ".sdl") begin fail("2 disc table read-back (name, dword 15)"); $display("  %h", d32); end
    cpr(1, 1, d32); if (d32 != ((2 << 24) | (1 << 12) | 3)) begin fail("2 disc table read-back (flags: name cut)"); $display("  %h", d32); end
    cpw(1, 0, 32'h10000 | (2 * 32 + 16));
    cpr(1, 1, d32); if (d32 != ((5 << 12) | 4)) begin fail("2 disc table read-back (extents)"); $display("  %h", d32); end
    cpr(1, 1, d32); if (d32 != 64) fail("2 disc table read-back (size)");
    cpr(1, 1, d32); if (d32 != ((0 << 16) | (2 << 8) | 64)) begin fail("2 disc table read-back (MSF 00:02:64)"); $display("  %h", d32); end

    // ---- 3: drive on, no disc: the ATAPI signature; IDENTIFY DEVICE aborted with the signature
    cd_ctl(32'h1);
    f6(8'h04); repeat (4) @(negedge clk); f6(8'h00); repeat (4) @(negedge clk);       // software reset
    sel_slave;
    rg_rd(2, v); rg_rd(3, v2); rg_rd(4, v3); rg_rd(5, v4); rg_rd(7, x);
    if (v != 1 || v2 != 1 || v3 != 8'h14 || v4 != 8'hEB) begin fail("3 signature after reset"); $display("  %h %h %h %h", v, v2, v3, v4); end
    if (x[7:0] != 8'h00) begin fail("3 status after reset (00h)"); $display("  %h", x[7:0]); end
    sel_master; rg_rd(7, v); if (v != 8'h50 && v != 8'h52) begin fail("3 the master's status after reset"); $display("  %h", v); end
    sel_slave; rg_wr(4, 8'h00); rg_wr(5, 8'h00); rg_wr(7, 8'hEC);
    wait_nbsy(v); firq = irq; rg_rd(1, v2); rg_rd(4, v3); rg_rd(5, v4); rg_rd(7, v);
    if (v != 8'h41 || v2 != 8'h04 || v3 != 8'h14 || v4 != 8'hEB || !firq) begin fail("3 IDENTIFY DEVICE: aborted, signature"); $display("  %h %h %h %h %b", v, v2, v3, v4, firq); end
    if (irq) fail("3 IRQ still up after the status read");

    // ---- 4: IDENTIFY PACKET DEVICE
    sel_slave; rg_wr(7, 8'hA1);
    wait_nbsy(v);
    if (v != 8'h58 || !irq) begin fail("4 IDENTIFY PACKET: DRQ, IRQ"); $display("  %h", v); end
    rg_rd(7, v);
    for (k = 0; k < 256; k = k + 1) begin data16(w16); rb[2 * k] = w16[7:0]; rb[2 * k + 1] = w16[15:8]; end
    wait_nbsy(v);
    if (v != 8'h50) begin fail("4 IDENTIFY PACKET: status after"); $display("  %h", v); end
    if ({ rb[1], rb[0] } != 16'h85C0) begin fail("4 word 0 (ATAPI, CD-ROM, removable, 12-byte packets)"); $display("  %h%h", rb[1], rb[0]); end
    // model (words 27-46), characters swapped in each word
    for (k = 0; k < 17; k = k + 1) if (rb[54 + (k ^ 1)] != (("OPEN486 SD CD-ROM" >> (8 * (16 - k))) & 8'hFF))
        begin fail("4 model string"); k = 99; end
    if ({ rb[99], rb[98] } != 16'h0200) fail("4 word 49 (LBA, no DMA)");
    if ({ rb[129], rb[128] } != 16'h0003) fail("4 word 64 (PIO 3 / 4)");
    if (({ rb[165], rb[164] } & 16'h0010) == 0) fail("4 word 82 (PACKET feature set)");

    // ---- 5: no disc: TEST UNIT READY -> NOT READY, medium not present; INQUIRY; MODE SENSE (door closed, no disc)
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "5 TEST UNIT READY, no disc");
    sense(2, 8'h3A, 8'h00, "5 sense: medium not present");
    packet(cdb(8'h12, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("5 INQUIRY status");
    if (rn != 36 || rb[0] != 8'h05 || rb[1] != 8'h80 || rb[4] != 8'h1F) begin fail("5 INQUIRY: CD-ROM, removable"); $display("  %0d %h %h", rn, rb[0], rb[1]); end
    for (k = 0; k < 8; k = k + 1) if (rb[8 + k] != (("OPEN486 " >> (8 * (7 - k))) & 8'hFF)) begin fail("5 INQUIRY vendor"); k = 99; end
    for (k = 0; k < 9; k = k + 1) if (rb[16 + k] != (("SD CD-ROM" >> (8 * (8 - k))) & 8'hFF)) begin fail("5 INQUIRY product"); k = 99; end
    packet(cdb(8'h5A, 0, 8'h2A, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); ok("5 MODE SENSE 2A");
    if (rn != 28 || { rb[0], rb[1] } != 26 || rb[2] != 8'h70 || rb[8] != 8'h2A || rb[9] != 8'h12) begin fail("5 MODE SENSE page 2A, no disc"); $display("  %0d %h%h %h %h", rn, rb[0], rb[1], rb[2], rb[8]); end
    packet(cdb(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "5 READ CAPACITY, no disc");
    packet(cdb(8'h28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(2, "5 READ(10), no disc");

    // ---- 6: load disc 0: UNIT ATTENTION once (INQUIRY / REQUEST SENSE / GET EVENT STATUS do not take it)
    cd_ctl(32'h0003);                                        // on, load disc 0
    cpr(1, 0, d32);
    if (d32[29] != 1'b1 || d32[28] != 1'b1 || d32[23:16] != 0) begin fail("6 port status: disc 0 present, changed"); $display("  %h", d32); end
    packet(cdb(8'h12, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("6 INQUIRY before the UNIT ATTENTION");
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE); ok("6 GET EVENT STATUS");
    if (rn != 8 || rb[2] != 8'h04 || rb[4] != 8'h02 || rb[5] != 8'h02) begin fail("6 GET EVENT STATUS: new medium, present"); $display("  %0d %h %h %h", rn, rb[2], rb[4], rb[5]); end
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE);
    if (rb[4] != 8'h00) fail("6 GET EVENT STATUS: the event once");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "6 TEST UNIT READY: UNIT ATTENTION");
    sense(6, 8'h28, 8'h00, "6 sense: medium may have changed");
    sense(0, 8'h00, 8'h00, "6 sense: cleared after REQUEST SENSE");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("6 TEST UNIT READY after the UNIT ATTENTION");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("6 TEST UNIT READY again");

    // ---- 7: READ CAPACITY, READ TOC (formats 0 / 1, LBA / MSF, from track AAh), READ SUB-CHANNEL
    packet(cdb(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("7 READ CAPACITY");
    if (rn != 8 || { rb[0], rb[1], rb[2], rb[3] } != 11 || { rb[4], rb[5], rb[6], rb[7] } != 2048) fail("7 READ CAPACITY: 11, 2048");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("7 READ TOC");
    if (rn != 20 || { rb[0], rb[1] } != 18 || rb[2] != 1 || rb[3] != 1 || rb[5] != 8'h14 || rb[6] != 1 ||
        { rb[8], rb[9], rb[10], rb[11] } != 0 || rb[14] != 8'hAA || { rb[16], rb[17], rb[18], rb[19] } != 12)
        fail("7 READ TOC format 0, LBA");
    packet(cdb(8'h43, 2, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("7 READ TOC MSF");
    if (rn != 20 || { rb[8], rb[9], rb[10], rb[11] } != 32'h00000200 || { rb[16], rb[17], rb[18], rb[19] } != 32'h0000020C)
        begin fail("7 READ TOC format 0, MSF (lead-out 00:02:12)"); $display("  %h%h%h%h", rb[16], rb[17], rb[18], rb[19]); end
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 8'hAA, 0, 100, 0, 0, 0), 16'hFFFE); ok("7 READ TOC from AAh");
    if (rn != 12 || rb[6] != 8'hAA || { rb[8], rb[9], rb[10], rb[11] } != 12) fail("7 READ TOC from the lead-out");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 2, 0, 100, 0, 0, 0), 16'hFFFE); chk(5, "7 READ TOC from track 2: invalid field");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 8'h40, 0, 0), 16'hFFFE); ok("7 READ TOC format 1 (byte 9)");
    if (rn != 12 || { rb[0], rb[1] } != 10 || rb[6] != 1) fail("7 READ TOC session information");
    packet(cdb(8'h43, 0, 1, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("7 READ TOC format 1 (byte 2)");
    if (rn != 12) fail("7 READ TOC format 1 length");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE); ok("7 READ TOC, allocation 4");
    if (rn != 4) fail("7 READ TOC: the allocation length");
    packet(cdb(8'h42, 0, 8'h40, 1, 0, 0, 0, 0, 16, 0, 0, 0), 16'hFFFE); ok("7 READ SUB-CHANNEL");
    if (rn != 16 || rb[1] != 8'h15) fail("7 READ SUB-CHANNEL: no audio status");

    // ---- 8: MODE SENSE pages, MODE SELECT (data out), START STOP, PREVENT ALLOW, SEEK, GET CONFIGURATION, unknown
    packet(cdb(8'h5A, 0, 8'h3F, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); ok("8 MODE SENSE 3F");
    if (rn != 60 || { rb[0], rb[1] } != 58 || rb[2] != 8'h01 || rb[8] != 8'h01 || rb[16] != 8'h0D || rb[24] != 8'h0E || rb[40] != 8'h2A)
        begin fail("8 MODE SENSE all pages"); $display("  %0d %h %h %h %h %h", rn, rb[1], rb[2], rb[8], rb[16], rb[40]); end
    packet(cdb(8'h5A, 0, 8'h01, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); if (rn != 16 || rb[8] != 8'h01) fail("8 MODE SENSE 01");
    packet(cdb(8'h5A, 0, 8'h0D, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); if (rn != 16 || rb[8] != 8'h0D) fail("8 MODE SENSE 0D");
    packet(cdb(8'h5A, 0, 8'h0E, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); if (rn != 24 || rb[8] != 8'h0E) fail("8 MODE SENSE 0E");
    packet(cdb(8'h5A, 0, 8'h05, 0, 0, 0, 0, 0, 255, 0, 0, 0), 16'hFFFE); chk(5, "8 MODE SENSE page 05: invalid field");
    packet(cdb(8'h55, 8'h10, 0, 0, 0, 0, 0, 0, 16, 0, 0, 0), 16'hFFFE); ok("8 MODE SELECT");
    if (nblk != 1 || blk[0] != 16) fail("8 MODE SELECT: 16 bytes out");
    packet(cdb(8'h1E, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 PREVENT ALLOW MEDIUM REMOVAL");
    packet(cdb(8'h2B, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 SEEK");
    packet(cdb(8'h46, 0, 0, 0, 0, 0, 0, 0, 16, 0, 0, 0), 16'hFFFE); ok("8 GET CONFIGURATION");
    if (rn != 16 || { rb[6], rb[7] } != 16'h0008 || { rb[12], rb[13] } != 16'h0008 || rb[14] != 1) fail("8 GET CONFIGURATION: CD-ROM profile, current");
    packet(cdb(8'hBE, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "8 READ CD: invalid command");
    sense(5, 8'h20, 8'h00, "8 sense: invalid command operation code");
    packet(cdb(8'h28, 0, 0, 0, 0, 11, 0, 0, 2, 0, 0, 0), 16'hFFFE); chk(5, "8 READ past the end");
    sense(5, 8'h21, 8'h00, "8 sense: LBA out of range");
    packet(cdb(8'h28, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 READ of 0 sectors");
    if (rn != 0) fail("8 READ of 0 sectors moved data");
    packet(cdb(8'h1B, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 START STOP: eject");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "8 TEST UNIT READY after the eject");
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE);
    if (rb[4] != 8'h03 || rb[5] != 8'h00) fail("8 GET EVENT STATUS: removal, no medium");
    packet(cdb(8'h1B, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 START STOP: load");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "8 TEST UNIT READY after the load: UNIT ATTENTION");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("8 TEST UNIT READY: the disc is back");

    // ---- 9: the byte count limit: replies (8 / odd 7 / bigger than the reply), READ data (2048 multiples, the
    //         ring's 16 KB, below 2048)
    packet(cdb(8'h12, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0), 16'd8); ok("9 INQUIRY, limit 8");
    if (rn != 36 || nblk != 5 || blk[0] != 8 || blk[3] != 8 || blk[4] != 4) begin fail("9 INQUIRY in 8-byte blocks"); $display("  rn %0d nblk %0d", rn, nblk); end
    if (rb[0] != 8'h05 || rb[8] != "O") fail("9 INQUIRY data in 8-byte blocks");
    packet(cdb(8'h12, 0, 0, 0, 36, 0, 0, 0, 0, 0, 0, 0), 16'd7); ok("9 INQUIRY, limit 7");
    if (rn != 36 || nblk != 6 || blk[0] != 6) begin fail("9 INQUIRY in 6-byte blocks (odd limit)"); $display("  rn %0d nblk %0d blk0 %0d", rn, nblk, blk[0]); end
    packet(cdb(8'h12, 0, 0, 0, 11, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
    if (rn != 11 || nblk != 1 || blk[0] != 11) fail("9 INQUIRY, allocation 11: one 11-byte block");
    rd10(0, 0, 12, 16'd4096, "9 READ(10) 12 sectors, limit 4096");
    if (nblk != 6 || blk[0] != 4096) begin fail("9 READ: 4096-byte blocks"); $display("  nblk %0d blk0 %0d", nblk, blk[0]); end
    rd10(0, 0, 12, 16'hFFFF, "9 READ(10) 12 sectors, limit FFFFh");
    if (nblk != 2 || blk[0] != 16384 || blk[1] != 8192) begin fail("9 READ: 16 KB then 8 KB"); $display("  nblk %0d blk0 %0d", nblk, blk[0]); end
    rd10(0, 1, 3, 16'd3000, "9 READ(10) 3 sectors, limit 3000");
    if (nblk != 3 || blk[0] != 2048) fail("9 READ: 2048-byte blocks (limit 3000)");
    rd10(0, 2, 2, 16'd1000, "9 READ(10) 2 sectors, limit 1000");
    if (nblk != 5 || blk[0] != 1000 || blk[4] != 96) begin fail("9 READ: 1000-byte blocks"); $display("  nblk %0d", nblk); end
    rd10(0, 0, 1, 16'd0, "9 READ(10) limit 0 (taken as FFFEh)");

    // ---- 10: READ across the extents: each sector alone (backwards: new streams), then on in order (the read-ahead
    //          and the stream's own extent changes), READ(12), the 5-extent disc in one command and in pieces
    for (k = 11; k >= 0; k = k - 1) rd10(0, k, 1, 16'hFFFE, "10 READ(10) one sector, backwards");
    for (k = 0; k < 12; k = k + 1) rd10(0, k, 1, 16'hFFFE, "10 READ(10) one sector, in order");
    packet(cdb(8'hA8, 0, 0, 0, 0, 1, 0, 0, 0, 10, 0, 0), 16'hFFFE); ok("10 READ(12)");
    x = 0; for (k = 0; k < rn; k = k + 1) if (rb[k] !== ipat(0, 4 + k / 512, k % 512)) x = x + 1;
    if (rn != 20480 || x) fail("10 READ(12) data");
    cd_ctl(32'h0203);                                        // disc 2
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "10 disc 2: UNIT ATTENTION");
    rd10(2, 0, 64, 16'hFFFE, "10 disc 2: 64 sectors in one READ");
    for (k = 0; k < 64; k = k + 5) rd10(2, k, (k + 5 <= 64) ? 5 : 64 - k, 16'h8000, "10 disc 2: 5 sectors at a time");
    rd10(2, 9, 1, 16'hFFFE, "10 disc 2: the sector with the 1-block extent");

    // ---- 11: the hard disk (master) between CD reads: its data, then the CD again
    hd_read(5, 3, "11 hard disk read after the CD");
    rd10(2, 20, 8, 16'hFFFE, "11 CD read after the hard disk");
    hd_read(100, 40, "11 hard disk read (40 sectors)");
    rd10(2, 28, 4, 16'hFFFE, "11 CD read after the hard disk (2)");

    // ---- 12: DEVICE RESET: the signature, status 00h; the disc stays
    sel_slave; rg_wr(7, 8'h08); repeat (10) @(negedge clk);
    rg_rd(4, v3); rg_rd(5, v4); rg_rd(7, v);
    if (v != 8'h00 || v3 != 8'h14 || v4 != 8'hEB) begin fail("12 DEVICE RESET: signature, status 00h"); $display("  %h %h %h", v, v3, v4); end
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("12 TEST UNIT READY after DEVICE RESET");
    // CHECK POWER MODE, SET FEATURES (Windows sends it to the CD too)
    sel_slave; rg_wr(7, 8'hE5); wait_nbsy(v); rg_rd(2, v2); rg_rd(7, v);
    if (v != 8'h50 || v2 != 8'hFF) fail("12 CHECK POWER MODE");
    rg_wr(1, 8'h03); rg_wr(2, 8'h0C); rg_wr(7, 8'hEF); wait_nbsy(v); rg_rd(7, v);
    if (v != 8'h50) fail("12 SET FEATURES");

    // ---- 16: discs with tracks (docs/CDROM_AUDIO.md): the pool through region 3 and read back; disc 5 = raw MODE1
    //          track 1 (LBA 0-9), a gap (10-11), audio tracks 2 (12-19) and 3 (20-24); disc 6 = raw MODE2 form 1
    //          track 1 (0-5), audio track 2 (6-8); disc 7 = a cooked track 1 (disc 1's image) and 69 audio tracks
    //          (READ TOC over 512 bytes). READ TOC from the pool, READ CAPACITY, raw READs byte for byte (16- and
    //          32-bit PIO, odd byte count limits, the read-ahead), READ of a gap / audio track: 5/64h
    cd_ext(40, 0, 7000); cd_ext(41, 50, 7200); cd_ext(42, 0, 7400); cd_ext(43, 0, 4000);
    cd_disc(5, "Tracks MODE1", 40, 2, 10, 0); cd_tracks(5, 100, 3, 1, 106, 25);
    cd_trk(100, 4, 1, 0, 10, 0); cd_trk(101, 0, 3, 12, 8, 1470); cd_trk(102, 0, 3, 20, 5, 2646);
    cd_disc(6, "Tracks MODE2", 42, 1, 6, 0); cd_tracks(6, 200, 2, 1, 42, 9);
    cd_trk(200, 4, 2, 0, 6, 0); cd_trk(201, 0, 3, 6, 3, 882);
    cd_disc(7, "Seventy tracks", 43, 1, 4, 0); cd_tracks(7, 300, 70, 1, 16, 4 + 69 * 10);
    cd_trk(300, 4, 0, 0, 4, 0);
    for (k = 1; k < 70; k = k + 1) cd_trk(300 + k, 0, 3, 4 + (k - 1) * 10, 10, 0);
    cpr(1, 0, d32);
`ifdef CD_AUDIO
    if (!d32[26]) fail("16 status: the tracks bit (CD_AUDIO)");
`else
    // without CD_AUDIO: no tracks bit, region 3 reads 0, disc 5 is one 10-sector data track as before
    if (d32[26]) fail("16 status: the tracks bit without CD_AUDIO");
    cpw(1, 0, 32'h30000 | (101 * 4)); cpr(1, 1, d32);
    if (d32 != 0) fail("16 region 3 without CD_AUDIO");
    cd_ctl(32'h0503); packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC without CD_AUDIO");
    if (rn != 20 || rb[3] != 1) fail("16 READ TOC without CD_AUDIO: one track");
    packet(cdb(8'h28, 0, 0, 0, 0, 12, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "16 READ past the size without CD_AUDIO");
    sense(5, 8'h21, 8'h00, "16 sense 5/21/00 without CD_AUDIO");
    rd10(3, 0, 10, 16'hFFFE, "16 disc 5 cooked without CD_AUDIO");
`endif
`ifdef CD_AUDIO
    // the pool read back: entry 101
    cpw(1, 0, 32'h30000 | (101 * 4)); cpr(1, 1, d32); cpr(1, 1, d32b);
    if (d32 != 32'h0C00000C || d32b != 8) begin fail("16 pool read-back, dwords 0-1"); $display("  %h %h", d32, d32b); end
    cpr(1, 1, d32); cpr(1, 1, d32b);
    if (d32 != 1470 || d32b != 32'h0002_0C) begin fail("16 pool read-back, dwords 2-3"); $display("  %h %h", d32, d32b); end
    cd_ctl(32'h0503);                                        // disc 5
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16 disc 5: UNIT ATTENTION");
    packet(cdb(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("16 READ CAPACITY");
    if ({ rb[0], rb[1], rb[2], rb[3] } != 9) fail("16 READ CAPACITY: the data track's last LBA (9)");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC");
    if (rn != 36 || { rb[0], rb[1] } != 34 || rb[2] != 1 || rb[3] != 3) begin fail("16 READ TOC header (3 tracks)"); $display("  rn %0d %h%h %h %h", rn, rb[0], rb[1], rb[2], rb[3]); end
    toce(0, 4, 1, 0, "16 TOC track 1"); toce(1, 0, 2, 12, "16 TOC track 2"); toce(2, 0, 3, 20, "16 TOC track 3");
    toce(3, 4, 8'hAA, 25, "16 TOC lead-out");
    packet(cdb(8'h43, 2, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC MSF");
    toce(0, 4, 1, 32'h00000200, "16 TOC MSF track 1"); toce(1, 0, 2, 32'h0000020C, "16 TOC MSF track 2");
    toce(2, 0, 3, 32'h00000214, "16 TOC MSF track 3"); toce(3, 4, 8'hAA, 32'h00000219, "16 TOC MSF lead-out");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 2, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC from track 2");
    if (rn != 28 || { rb[0], rb[1] } != 26 || rb[2] != 1 || rb[3] != 3) fail("16 READ TOC from track 2: header");
    toce(0, 0, 2, 12, "16 TOC from 2: track 2"); toce(2, 4, 8'hAA, 25, "16 TOC from 2: lead-out");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 3, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC from track 3");
    if (rn != 20) fail("16 READ TOC from track 3: 2 entries");
    toce(0, 0, 3, 20, "16 TOC from 3: track 3");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 8'hAA, 0, 100, 0, 0, 0), 16'hFFFE); ok("16 READ TOC from AAh");
    if (rn != 12) fail("16 READ TOC from AAh: 1 entry");
    toce(0, 4, 8'hAA, 25, "16 TOC from AAh: lead-out");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 4, 0, 100, 0, 0, 0), 16'hFFFE); chk(5, "16 READ TOC from track 4: invalid field");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'd10); ok("16 READ TOC, limit 10");
    if (rn != 36 || nblk != 4) begin fail("16 READ TOC in 10-byte blocks"); $display("  rn %0d nblk %0d", rn, nblk); end
    toce(3, 4, 8'hAA, 25, "16 TOC in 10-byte blocks: lead-out");
    rdt(3, 0, 10, 16'hFFFE, 0, 0, 1, "16 raw MODE1: 10 sectors in one READ");
    for (k = 9; k >= 0; k = k - 1) rdt(3, k, 1, 16'hFFFE, 0, 0, 1, "16 raw MODE1: one sector, backwards");
    for (k = 0; k < 10; k = k + 3) rdt(3, k, (k + 3 <= 10) ? 3 : 10 - k, 16'hFFFE, 0, 0, 1, "16 raw MODE1: 3 at a time");
    rdt(3, 1, 5, 16'd1000, 0, 0, 1, "16 raw MODE1: limit 1000");
    rdt(3, 2, 7, 16'd2050, 0, 0, 1, "16 raw MODE1: limit 2050");
    use32 = 1;
    rdt(3, 0, 10, 16'hFFFE, 0, 0, 1, "16 raw MODE1: 32-bit PIO");
    rdt(3, 3, 4, 16'd1000, 0, 0, 1, "16 raw MODE1: 32-bit PIO, limit 1000");
    use32 = 0;
    packet(cdb(8'h28, 0, 0, 0, 0, 9, 0, 0, 2, 0, 0, 0), 16'hFFFE); chk(5, "16 READ into the gap");
    sense(5, 8'h64, 8'h00, "16 sense 5/64/00 (into the gap)");
    packet(cdb(8'h28, 0, 0, 0, 0, 10, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "16 READ of the gap");
    sense(5, 8'h64, 8'h00, "16 sense 5/64/00 (the gap)");
    packet(cdb(8'h28, 0, 0, 0, 0, 12, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "16 READ of an audio track");
    sense(5, 8'h64, 8'h00, "16 sense 5/64/00 (audio)");
    packet(cdb(8'h28, 0, 0, 0, 0, 24, 0, 0, 2, 0, 0, 0), 16'hFFFE); chk(5, "16 READ past the lead-out");
    sense(5, 8'h21, 8'h00, "16 sense 5/21/00 (past the lead-out)");
    rdt(3, 7, 3, 16'hFFFE, 0, 0, 1, "16 raw MODE1 after the errors");
    // a slow card (the PIO faster than the stream): the DRQ block waits for every block it needs, jumps included
    cd_ctl(32'h0203); packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
    rd10(2, 30, 8, 16'hFFFE, "16 disc 2 read (other data in the ring)");
    cd_ctl(32'h0503); packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE);
    card.nac = 3000;
    rdt(3, 0, 10, 16'hFFFE, 0, 0, 1, "16 raw MODE1, slow card");
    card.nac = 4;
`endif
`ifdef CD_AUDIO
    cd_ctl(32'h0603);                                        // disc 6
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16 disc 6: UNIT ATTENTION");
    rdt(4, 0, 6, 16'hFFFE, 0, 0, 2, "16 raw MODE2: 6 sectors");
    rdt(4, 5, 1, 16'hFFFE, 0, 0, 2, "16 raw MODE2: the last sector");
    use32 = 1; rdt(4, 1, 5, 16'd6000, 0, 0, 2, "16 raw MODE2: 32-bit, limit 6000"); use32 = 0;
    packet(cdb(8'h28, 0, 0, 0, 0, 6, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "16 MODE2 disc: READ of the audio track");
    cd_ctl(32'h0703);                                        // disc 7
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16 disc 7: UNIT ATTENTION");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 8'h03, 8'hFF, 0, 0, 0), 16'hFFFE); ok("16 READ TOC, 70 tracks");
    if (rn != 4 + 71 * 8 || { rb[0], rb[1] } != 4 + 71 * 8 - 2 || rb[3] != 70) begin fail("16 READ TOC, 70 tracks: header"); $display("  rn %0d", rn); end
    toce(0, 4, 1, 0, "16 70 tracks: track 1"); toce(1, 0, 2, 4, "16 70 tracks: track 2");
    toce(63, 0, 64, 4 + 62 * 10, "16 70 tracks: track 64 (past 512 bytes)");
    toce(69, 0, 70, 4 + 68 * 10, "16 70 tracks: track 70"); toce(70, 4, 8'hAA, 4 + 69 * 10, "16 70 tracks: lead-out");
    packet(cdb(8'h43, 2, 0, 0, 0, 0, 65, 8'h03, 8'hFF, 0, 0, 0), 16'hFFFE); ok("16 READ TOC from track 65, MSF");
    if (rn != 4 + 7 * 8) fail("16 READ TOC from track 65: 6 tracks + the lead-out");
    toce(0, 0, 65, 32'h00000000 | ((((4 + 63 * 10 + 150) / 4500) << 16) | ((((4 + 63 * 10 + 150) % 4500) / 75) << 8) | ((4 + 63 * 10 + 150) % 75)), "16 TOC MSF track 65");
    rd10(1, 0, 4, 16'hFFFE, "16 disc 7: the cooked track 1 (disc 1's data)");
    packet(cdb(8'h28, 0, 0, 0, 0, 4, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "16 disc 7: READ of track 2 (audio)");
`endif

`ifdef CD_AUDIO
    // ---- 17: CD audio (disc 8): PLAY(10) over a gap, every sample; 13h once; PLAY MSF into the data track; the
    //          errors; pause / resume; the sub-channel while playing; CD / disk reads and a disk write during a
    //          play (no underrun, every sample); a slow card (underruns, still every sample); STOP, SEEK
    cd_disc(8, "Audio disc", 40, 2, 14, 0); cd_tracks(8, 400, 3, 1, 106, 14);
    cd_trk(400, 0, 3, 0, 4, 0); cd_trk(401, 0, 3, 6, 5, 588); cd_trk(402, 4, 1, 11, 3, 1323);
    cd_ctl(32'h0803);
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "17 disc 8: UNIT ATTENTION");
    packet(cdb(8'h42, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE); ok("17 READ SUB-CHANNEL, idle");
    if (rb[1] != 8'h15) fail("17 audio status before a play: 15h");
    x = ns;
    packet(cdb(8'h45, 0, 0, 0, 0, 1, 0, 0, 7, 0, 0, 0), 16'hFFFE); ok("17 PLAY AUDIO(10) 1 +7");
    subq(0); ok("17 READ SUB-CHANNEL while playing");
    if (rb[1] != 8'h11 || rb[5] != 8'h10 || rb[6] != 1 || rb[7] != 1) begin fail("17 sub-channel: playing, track 1, index 1"); $display("  %h %h %h %h", rb[1], rb[5], rb[6], rb[7]); end
    au_wait(40);
    play_chk(x, 1, 7, "17 PLAY 1 +7: the samples (gap 4-5 silent)");
    if (dut.a_pos != 8) begin fail("17 position after the play: 8"); $display("  %0d", dut.a_pos); end
    if (dut.u_cnt != 0) begin fail("17 underruns in a plain play"); $display("  %0d", dut.u_cnt); end
    packet(cdb(8'h42, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE);
    if (rb[1] != 8'h13) fail("17 audio status after the play: 13h");
    packet(cdb(8'h42, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE);
    if (rb[1] != 8'h15) fail("17 audio status 13h reported once, then 15h");
    // MSF 00:02:06 (LBA 6) to 00:02:14 (14): the data track (11) ends it
    x = ns;
    packet(cdb(8'h47, 0, 0, 0, 2, 6, 0, 2, 14, 0, 0, 0), 16'hFFFE); ok("17 PLAY AUDIO MSF 6-14");
    au_wait(40);
    play_chk(x, 6, 5, "17 PLAY MSF: track 2, then the data track ends it");
    if (dut.a_st != 3'd3) fail("17 PLAY MSF: completed at the data track");
    // the errors
    packet(cdb(8'h45, 0, 0, 0, 0, 11, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "17 PLAY in the data track");
    sense(5, 8'h64, 8'h00, "17 sense 5/64/00 (PLAY in data)");
    packet(cdb(8'h45, 0, 0, 0, 0, 4, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "17 PLAY in the gap");
    packet(cdb(8'h45, 0, 0, 0, 0, 13, 0, 0, 2, 0, 0, 0), 16'hFFFE); chk(5, "17 PLAY past the lead-out");
    sense(5, 8'h21, 8'h00, "17 sense 5/21/00 (PLAY past the end)");
    packet(cdb(8'h47, 0, 0, 0, 2, 9, 0, 2, 6, 0, 0, 0), 16'hFFFE); chk(5, "17 PLAY MSF, end before start");
    sense(5, 8'h24, 8'h00, "17 sense 5/24/00 (MSF end < start)");
    packet(cdb(8'h45, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17 PLAY of 0 sectors");
    packet(cdb(8'h4B, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(5, "17 RESUME with nothing paused");
    sense(5, 8'h2C, 8'h00, "17 sense 5/2C/00");
    // pause / resume: no sample lost or repeated, the position held while paused
    x = ns;
    packet(cdb(8'hA5, 0, 0, 0, 0, 0, 0, 0, 0, 10, 0, 0), 16'hFFFE); ok("17 PLAY AUDIO(12) 0 +10");
    repeat (150000) @(negedge clk);
    packet(cdb(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17 PAUSE");
    n = ns; v = dut.a_pos;
    if (v != (n - x) / 588 || dut.a_sc != (n - x) % 588) begin fail("17 PAUSE: the position is not samples / 588"); $display("  %0d samples, LBA %0d + %0d", n - x, v, dut.a_sc); end
    subq(1); ok("17 READ SUB-CHANNEL paused (MSF)");
    if (rb[1] != 8'h12) fail("17 sub-channel: paused (12h)");
    if (rb[9] != 0 || rb[10] != 2 || rb[11] != v) begin fail("17 sub-channel MSF absolute"); $display("  %h %h %h, pos %0d", rb[9], rb[10], rb[11], v); end
    repeat (200000) @(negedge clk);
    if (ns != n || dut.a_pos != v) fail("17 PAUSE: the output moved");
    packet(cdb(8'h4B, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0), 16'hFFFE); ok("17 RESUME");
    // the sub-channel in track 2 (LBA 6-10): relative address, track 2
    while (dut.a_pos < 7) @(negedge clk);
    subq(0); ok("17 READ SUB-CHANNEL in track 2");
    d32 = { rb[8], rb[9], rb[10], rb[11] }; d32b = { rb[12], rb[13], rb[14], rb[15] };
    if (rb[6] != 2 || rb[7] != 1 || d32b != d32 - 6 || d32 < 7) begin fail("17 sub-channel: track 2, relative = absolute - 6"); $display("  t %0d i %0d abs %0d rel %0d", rb[6], rb[7], d32, d32b); end
    au_wait(40);
    play_chk(x, 0, 10, "17 PLAY 0 +10 with a pause: the samples");
    // reads and a write while playing: the audio takes the card between their blocks
    x = ns; k = dut.u_cnt;
    packet(cdb(8'h45, 0, 0, 0, 0, 0, 0, 0, 11, 0, 0, 0), 16'hFFFE); ok("17 PLAY 0 +11 (with traffic)");
    rdt(3, 11, 3, 16'hFFFE, 11, 1323, 1, "17 raw READ during the play");
    hd_read(5, 40, "17 disk read during the play");
    hd_write(300, 24, "17 disk write during the play");
    rdt(3, 11, 3, 16'd2048, 11, 1323, 1, "17 raw READ during the play (2)");
    hd_read(100, 60, "17 disk read during the play (2)");
    if (dut.a_st != 3'd1) fail("17 the traffic outlasted the play (make the play longer)");
    au_wait(60);
    play_chk(x, 0, 11, "17 PLAY with traffic: the samples");
    if (dut.u_cnt != k) begin fail("17 underruns with traffic"); $display("  %0d", dut.u_cnt - k); end
    bad = 0;
    for (n = 0; n < 24 * 512; n = n + 1) if (card.mem[(300 + n / 512) * 512 + n % 512] !== 8'((300 + n / 512) * 11 + (n % 512) * 3 + 7)) bad = bad + 1;
    if (bad) begin fail("17 the disk write's data on the card"); $display("  %0d bad bytes", bad); end
    // a slow card: underruns (counted, region 2), the position held, still every sample
    x = ns;
    card.nac = 40000;
    packet(cdb(8'h45, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE); ok("17 PLAY on a slow card");
    au_wait(200);
    card.nac = 4;
    play_chk(x, 0, 4, "17 slow card: the samples");
    if (dut.u_cnt == k) fail("17 slow card: no underrun counted");
    cpw(1, 0, 32'h20000); cpr(1, 1, d32);
    if (d32 != dut.u_cnt) begin fail("17 the underrun count in region 2"); $display("  %h", d32); end
    // STOP, SEEK
    packet(cdb(8'h45, 0, 0, 0, 0, 0, 0, 0, 10, 0, 0, 0), 16'hFFFE); ok("17 PLAY (to stop)");
    repeat (100000) @(negedge clk);
    packet(cdb(8'h4E, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17 STOP PLAY");
    n = ns; repeat (100000) @(negedge clk);
    if (ns != n || dut.a_st != 0) fail("17 STOP: still playing");
    packet(cdb(8'h42, 0, 0, 0, 0, 0, 0, 0, 4, 0, 0, 0), 16'hFFFE);
    if (rb[1] != 8'h15) fail("17 audio status after STOP: 15h");
    packet(cdb(8'h4B, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(5, "17 PAUSE after STOP");
    packet(cdb(8'h45, 0, 0, 0, 0, 0, 0, 0, 10, 0, 0, 0), 16'hFFFE); ok("17 PLAY (to seek)");
    repeat (50000) @(negedge clk);
    packet(cdb(8'h2B, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17 SEEK");
    if (dut.a_st != 0) fail("17 SEEK did not stop the audio");
    rdt(3, 11, 3, 16'hFFFE, 11, 1323, 1, "17 raw READ after the audio");
    hd_read(7, 2, "17 disk read after the audio");

    // ---- 17b: a .cue disc as the BIOS builds it (disc 9): a track per file, files in their own extents, the last
    //           in two; played as Windows' CD Player does: PLAY MSF from a track to the lead-out, READ SUB-CHANNEL
    //           and TEST UNIT READY while it plays; single tracks; the next track while one plays; every sample
    cd_ext(50, 0, 7500); cd_ext(51, 12, 7520); cd_ext(52, 35, 7560); cd_ext(53, 58, 7700); cd_ext(54, 70, 7650);
    cd_disc(9, "Cue disc", 50, 5, 3, 0); cd_tracks(9, 410, 4, 1, 81, 20);
    cd_trk(410, 4, 0, 0, 3, 0); cd_trk(411, 0, 3, 5, 5, 384); cd_trk(412, 0, 3, 10, 5, 1120);
    cd_trk(413, 0, 3, 15, 5, 1856);
    cd_ctl(32'h0903);
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "17b disc 9: UNIT ATTENTION");
    pdisc = 9;
    play9(5, 20, "17b PLAY track 2 to the lead-out");
    play9(15, 20, "17b PLAY track 4 (the last file) to the lead-out");
    play9(5, 10, "17b PLAY track 2 alone");
    play9(10, 20, "17b PLAY track 3 to the lead-out");
    play9(15, 20, "17b PLAY track 4 again");
    // the next track while one plays (CD Player's skip): the new play's samples from its start
    packet(cdb(8'h47, 0, 0, 0, 2, 5, 0, 2, 20, 0, 0, 0), 16'hFFFE); ok("17b PLAY track 2 (to skip)");
    repeat (300000) @(negedge clk);
    play9(10, 20, "17b PLAY track 3 while track 2 plays");
    packet(cdb(8'h47, 0, 0, 0, 2, 10, 0, 2, 20, 0, 0, 0), 16'hFFFE); ok("17b PLAY track 3 (to skip)");
    repeat (300000) @(negedge clk);
    play9(15, 20, "17b PLAY track 4 while track 3 plays");
    // a data READ of track 1 between plays, then the last track again
    rd9(0, 3, "17b READ of the data track");
    play9(15, 20, "17b PLAY track 4 after a data read");
    // CD Player's eject button twice (START STOP UNIT eject, then load), mid-play and idle; then plays
    packet(cdb(8'h47, 0, 0, 0, 2, 5, 0, 2, 20, 0, 0, 0), 16'hFFFE); ok("17b PLAY (to eject)");
    repeat (300000) @(negedge clk);
    packet(cdb(8'h1B, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17b eject while playing");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "17b TEST UNIT READY: ejected");
    repeat (200000) @(negedge clk);
    packet(cdb(8'h1B, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17b load");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "17b load: UNIT ATTENTION");
    packet(cdb(8'h43, 0, 0, 0, 0, 0, 0, 0, 100, 0, 0, 0), 16'hFFFE); ok("17b READ TOC after the load");
    play9(5, 20, "17b PLAY after eject + load (mid-play)");
    packet(cdb(8'h1B, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17b eject idle");
    packet(cdb(8'h1B, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("17b load (2)");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "17b load (2): UNIT ATTENTION");
    play9(10, 20, "17b PLAY after eject + load (idle)");
    pdisc = 8;
`endif
`else
    // (-DONLY18: the floppy sections alone: the drive on with section 17b's disc 9)
    cd_ctl(32'h0001);
    cd_ext(0, 0, 1000); cd_ext(1, 9, 3000); cd_ext(2, 30, 2000); cd_disc(0, "Disc 0", 0, 3, 12, 0);
    cd_ext(50, 0, 7500); cd_ext(51, 12, 7520); cd_ext(52, 35, 7560); cd_ext(53, 58, 7700); cd_ext(54, 70, 7650);
    cd_disc(9, "Cue disc", 50, 5, 3, 0); cd_tracks(9, 410, 4, 1, 81, 20);
    cd_trk(410, 4, 0, 0, 3, 0); cd_trk(411, 0, 3, 5, 5, 384); cd_trk(412, 0, 3, 10, 5, 1120);
    cd_trk(413, 0, 3, 15, 5, 1856);
    cd_ctl(32'h0903);
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "ONLY18 disc 9: UNIT ATTENTION");
`ifdef CD_AUDIO
    pdisc = 9;
`endif
`endif
`ifdef CD_AUDIO
    // ---- 17c: short disk reads at random places and moments while the audio plays: a read that starts while the audio has
    //           the card must not take the old read-ahead's stream, reopened after the turn, for its own
    pdisc = 9;
    cd_ctl(32'h0903); packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "17c disc 9: UNIT ATTENTION");
    for (n = 0; n < 12; n = n + 1) begin
        packet(cdb(8'h47, 0, 0, 0, 2, 5, 0, 2, 20, 0, 0, 0), 16'hFFFE); ok("17c PLAY");
        x = ns;
        while (dut.a_st == 3'd1) begin 
            if ($urandom % 3 != 0) hd_read($urandom % 260, 1 + $urandom % 4, "17c disk read while the audio plays");
            else hd_write(600 + $urandom % 90, 1 + $urandom % 4, "17c disk write while the audio plays");
            repeat ($urandom % 3000) @(negedge clk); end
        play_chk(x, 5, 15, "17c the samples");
    end
`endif
`ifdef FLOPPY
    // ---- 18: the floppy drive: status, the buffer, the table's second half, one block each way; then blocks at random
    //          moments while the disk reads and writes, the CD reads and CD audio plays: every byte of all of them
    cpr(1, 0, d32); if (!d32[25]) fail("18 status bit 25: the floppy drive");
    cpw(1, 0, 32'h50000); cpr(1, 1, d32); if (d32 != 32'h00FF4644) begin fail("18 no disk at first"); $display("  %h", d32); end
    cpw(1, 0, 32'h10000 | (32 * 32 + 5 * 32)); for (k = 0; k < 32; k = k + 1) cpw(1, 1, 32'hF1000000 + k);
    cpw(1, 0, 32'h10000 | (32 * 32 + 5 * 32)); for (k = 0; k < 32; k = k + 1) begin cpr(1, 1, d32); if (d32 != 32'hF1000000 + k) fail("18 the table's floppy half"); end
    cpw(1, 0, 32'h10000 | (5 * 32)); cpr(1, 1, d32); if (d32 == 32'hF1000000) fail("18 the floppy half is the discs' half");
    @(negedge clk); mn_ta = 32 * 32 + 5 * 32 + 9; @(negedge clk); @(negedge clk); if (mn_tq != 32'hF1000009) fail("18 the menu's port: the floppy half");
    cpw(1, 0, 32'h50001); cpw(1, 1, 32'h0510); cpw(1, 0, 32'h50000); cpr(1, 1, d32);
    if (d32 != 32'h30054644 || !mf_present || mf_cur != 5) begin fail("18 insert slot 5"); $display("  %h", d32); end
    cpw(1, 0, 32'h50001); cpw(1, 1, 32'h4); cpr(1, 1, d32); if (d32 != 32'h10054644) begin fail("18 clear changed"); $display("  %h", d32); end
    cpw(1, 0, 32'h50001); cpw(1, 1, 32'h8); cpr(1, 1, d32); if (d32 != 32'h20FF4644) begin fail("18 take the disk out"); $display("  %h", d32); end
    fd_rdblk(0); fd_wrblk(1); fd_rdblk(1); fd_rdblk(2); fd_rdblk(1);
    f_go = 1;
    for (k = 0; k < 6; k = k + 1) begin hd_read(10 + 40 * k, 60, "18 disk read"); repeat ($urandom % 20000) @(negedge clk); end
    f_stop;
`ifdef CD_AUDIO
    f_go = 1;
    for (k = 0; k < 4; k = k + 1) hd_write(400 + 40 * k, 40, "18 disk write");
    rd9(0, 3, "18 CD read"); rd9(0, 3, "18 CD read again");
    play9(5, 20, "18 PLAY with the floppy busy");
    packet(cdb(8'h47, 0, 0, 0, 2, 5, 0, 2, 20, 0, 0, 0), 16'hFFFE); ok("18 PLAY (disk and floppy with it)");
    x = ns; hd_read(10, 40, "18 disk read, audio and floppy"); hd_write(560, 24, "18 disk write, audio and floppy"); hd_read(50, 40, "18 disk read (2)");
    au_wait(400); play_chk(x, 5, 15, "18 the samples of that play");
    f_stop;
    bad = 0;
    for (n = 0; n < 160 * 512; n = n + 1) if (card.mem[(400 + n / 512) * 512 + n % 512] !== 8'((400 + n / 512) * 11 + (n % 512) * 3 + 7)) bad = bad + 1;
    for (n = 0; n < 24 * 512; n = n + 1) if (card.mem[(560 + n / 512) * 512 + n % 512] !== 8'((560 + n / 512) * 11 + (n % 512) * 3 + 7)) bad = bad + 1;
    if (bad) begin fail("18 the disk writes' data on the card"); $display("  %0d bad bytes", bad); end
    for (k = 400; k < 584; k = k + 1) for (n = 0; n < 512; n = n + 1) card.mem[k * 512 + n] = dpat(k, n);   // (as it was)
    if (f_play < 5 || f_kind[3] == 0) fail("18 coverage: not during a play / a disk write");
`endif
    f_go = 1; for (k = 0; k < 3; k = k + 1) hd_read(100, 30, "18 disk read (3)"); f_stop;
    bad = 0;
    for (k = 0; k < FN; k = k + 1) for (n = 0; n < 512; n = n + 1) if (card.mem[(FB + k) * 512 + n] !== fpat(k, fver[k], n)) bad = bad + 1;
    if (bad) begin fail("18 the floppy blocks on the card"); $display("  %0d bad bytes", bad); end
    if (f_kind[2] == 0) fail("18 coverage: no turn out of an open disk read");
    // a block that never reads: the error bit, the other streams go on; a good one clears it
    f_bad = 1; fd_cmd(FB + 3, 1); if (!fst32[30]) fail("18 a bad block: no error"); f_bad = 0; card.badrd = 0;
    fd_rdblk(3); hd_read(10, 4, "18 disk read after a bad block");
    $display("tb_atapi: floppy: %0d blocks (streams parked: none %0d, CD %0d, disk read %0d, disk write %0d; %0d during a play), underruns %0d",
             f_ops, f_kind[0], f_kind[1], f_kind[2], f_kind[3], f_play, dut.u_cnt);
`endif
    cd_ctl(32'h0003);
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16 disc 0 back: UNIT ATTENTION");
    rd10(0, 0, 12, 16'hFFFE, "16 disc 0 back: its data");

`ifndef ONLY18
    // ---- 16b: a disc without tracks past 1 GiB (589,824 sectors in 3 extents): sectors 0, 20000h and 80000h on are other
    //           places (19 bits of the sector number wrapped: wrong data at 80000h, an error at 20000h)
    cd_ext(40, 0, 1000); cd_ext(41, 32'h80000, 4000); cd_ext(42, 32'h200000, 5000);
    cd_disc(10, "Big", 40, 3, 32'h90000, 0); cd_ctl(32'h0A03);
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16b the big disc: UNIT ATTENTION");
    for (k = 0; k < 4; k = k + 1) begin
        e = (k == 0) ? 0 : (k == 1) ? 32'h20001 : (k == 2) ? 32'h80000 : 32'h80003;
        packet(cdb(8'h28, 0, e >> 24, e >> 16, e >> 8, e, 0, 0, 2, 0, 0, 0), 16'hFFFE); ok("16b READ of the big disc");
        bad = 0;
        for (n = 0; n < 4096; n = n + 1)
            if (rb[n] !== ipat((k == 0) ? 0 : (k == 1) ? 1 : 2, (e & 32'hFFFF) * 4 + n / 512, n % 512)) bad = bad + 1;
        if (rn != 4096 || bad) begin fail("16b the big disc's data"); $display("  sector %h: %0d bytes, %0d bad", e, rn, bad); end
    end
    cd_ctl(32'h0003); packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "16b disc 0 back: UNIT ATTENTION");

    // ---- 13: a "too fragmented" entry does not load; no disc; the lock
    cd_ctl(32'h0303);
    cpr(1, 0, d32); if (d32[29]) fail("13 a too-fragmented disc loaded");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "13 TEST UNIT READY: no disc");
    // the tables complete (control bit 3: the disc menu may use them); any table write takes it back
    if (mn_ok) fail("13 the menu's tables complete before control bit 3");
    cd_ctl(32'h0009); cpr(1, 0, d32);
    if (!mn_ok || !d32[27]) begin fail("13 control bit 3: tables complete"); $display("  %h", d32); end
    cd_disc(31, "Spare", 0, 0, 0, 0);
    cpr(1, 0, d32); if (mn_ok || d32[27]) fail("13 a table write after control bit 3: complete still set");
    cd_ctl(32'h010B);                                        // disc 1, tables complete
    cpw(1, 0, 32'h80000000);                                 // lock
    cd_ext(0, 7, 7); cd_disc(1, "Changed", 0, 1, 1, 0); cd_ctl(32'h0000);   // all ignored
    cpr(1, 0, d32);
    if (!d32[31] || !d32[30] || !d32[29] || d32[23:16] != 1) begin fail("13 after the lock: on, disc 1"); $display("  %h", d32); end
    cpw(1, 0, 32'h80000000); cpr(1, 1, d32); cpr(1, 1, d32b);
    if (d32b != ex_c[0]) fail("13 an extent changed after the lock");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "13 disc 1: UNIT ATTENTION");
    rd10(1, 0, 4, 16'hFFFE, "13 disc 1 after the lock");
    // the disk size port still works next to the CD port
    cpr(0, 1, d32); if (d32[31:29] != 3'b100 && d32[31:29] != 3'b110) begin fail("13 the disk size port"); $display("  %h", d32); end

    // ---- 14: the disc menu (cd_menu.v's port), the BIOS's port locked: the table, disc changes, UNIT ATTENTION once,
    //          the media events
    if (!mn_ok || !mn_present || mn_cur != 8'd1) begin fail("14 menu port: tables complete, disc 1 in"); $display("  %b %b %0d", mn_ok, mn_present, mn_cur); end
    @(negedge clk); mn_ta = 2 * 32 + 17; @(negedge clk); @(negedge clk);
    if (mn_tq != 32'd64) begin fail("14 menu port: disc 2's size from the table"); $display("  %h", mn_tq); end
    mn_ta = 2 * 32; @(negedge clk); @(negedge clk);
    if (mn_tq != "csiD") begin fail("14 menu port: disc 2's name"); $display("  %h", mn_tq); end
    mn_ta = 1 * 32 + 15; @(negedge clk); @(negedge clk);
    if (mn_tq != ".sdl") begin fail("14 menu port: disc 1's name, dword 15"); $display("  %h", mn_tq); end
    mn_ta = 2 * 32; @(negedge clk); @(negedge clk);
    if (mn_tq != "csiD") begin fail("14 menu port: disc 2's name"); $display("  %h", mn_tq); end
    @(negedge clk); mn_idx = 2; mn_none = 0; mn_ld = 1; @(negedge clk); mn_ld = 0; repeat (10) @(negedge clk);
    if (!mn_present || mn_cur != 8'd2) fail("14 menu: disc 2 not in the drive");
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE); ok("14 GET EVENT STATUS after the menu's change");
    if (rb[4][3:0] != 4'h2 || rb[5] != 8'h02) begin fail("14 GET EVENT STATUS: new medium, present"); $display("  %h %h", rb[4], rb[5]); end
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE);
    if (rb[4][3:0] != 4'h0) fail("14 GET EVENT STATUS: the event reported once");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(6, "14 menu: UNIT ATTENTION");
    sense(6, 8'h28, 8'h00, "14 menu: sense 6/28/00");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("14 menu: TEST UNIT READY once the UNIT ATTENTION is taken");
    packet(cdb(8'h25, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("14 menu: READ CAPACITY");
    if ({ rb[0], rb[1], rb[2], rb[3] } != 63 || { rb[4], rb[5], rb[6], rb[7] } != 2048) fail("14 menu: disc 2's capacity");
    rd10(2, 40, 3, 16'hFFFE, "14 menu: disc 2's data");
    // "(no disc)": not ready, a removal event
    @(negedge clk); mn_none = 1; mn_ld = 1; @(negedge clk); mn_ld = 0; mn_none = 0; repeat (10) @(negedge clk);
    if (mn_present) fail("14 menu: no disc, still present");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); chk(2, "14 menu: no disc: not ready");
    packet(cdb(8'h4A, 1, 0, 0, 8'h10, 0, 0, 0, 8, 0, 0, 0), 16'hFFFE);
    if (rb[4][3:0] != 4'h3 || rb[5] != 8'h00) fail("14 GET EVENT STATUS: removal, no medium");
    // a too-fragmented entry: not loaded; then disc 0 back, UNIT ATTENTION once, its data
    @(negedge clk); mn_idx = 3; mn_ld = 1; @(negedge clk); mn_ld = 0; repeat (10) @(negedge clk);
    if (mn_present) fail("14 menu: a too-fragmented disc loaded");
    @(negedge clk); mn_idx = 0; mn_ld = 1; @(negedge clk); mn_ld = 0; repeat (10) @(negedge clk);
    packet(cdb(8'h28, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0), 16'hFFFE); chk(6, "14 menu: disc 0: READ gets UNIT ATTENTION");
    rd10(0, 0, 12, 16'hFFFE, "14 menu: disc 0's data");
    packet(cdb(8'h00, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0), 16'hFFFE); ok("14 menu: disc 0 ready");
    cpr(1, 0, d32); if (!d32[29] || d32[23:16] != 0 || !d32[31]) begin fail("14 menu: the BIOS's status: disc 0"); $display("  %h", d32); end

`else
    cd_ctl(32'h0009); cpw(1, 0, 32'h80000000);               // tables complete, locked
`endif
`ifdef FLOPPY
    // ---- 19: the port locked: the menu changes the floppy, the BIOS cannot, blocks and "clear changed" still work
    @(negedge clk); mn_fd = 1; mn_idx = 7; mn_ld = 1; @(negedge clk); mn_ld = 0; mn_fd = 0; repeat (5) @(negedge clk);
    if (!mf_present || mf_cur != 7 || mn_cur != 0 || !mn_present) fail("19 the menu's floppy change (and the disc stays)");
    cpw(1, 0, 32'h50001); cpw(1, 1, 32'h8); cpw(1, 0, 32'h50001); cpw(1, 1, 32'h310); cpr(1, 1, d32);
    if (d32 != 32'h30074644) begin fail("19 locked: insert / eject ignored"); $display("  %h", d32); end
    cpw(1, 0, 32'h50001); cpw(1, 1, 32'h4); cpr(1, 1, d32); if (d32 != 32'h10074644) fail("19 locked: clear changed");
    fd_wrblk(9); fd_rdblk(9);
    @(negedge clk); mn_fd = 1; mn_none = 1; mn_ld = 1; @(negedge clk); mn_ld = 0; mn_fd = 0; mn_none = 0; repeat (5) @(negedge clk);
    if (mf_present || !mn_present) fail("19 the menu: no disk");
`endif

    // ---- 15: the master as before
    hd_read(7, 2, "14 hard disk read");

    if (fails == 0) $display("tb_atapi: PASS"); else $display("tb_atapi: FAIL (%0d)", fails);
    $finish;
end
initial begin #4000000000; $display("tb_atapi: FAIL (timeout)"); $finish; end
endmodule
