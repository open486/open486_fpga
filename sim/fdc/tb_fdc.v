// The floppy controller (hw/rtl/port/fdc.v) with the real ide_sd + sd_host + dma8237 against the SD card model, driven as a
// PC's floppy driver drives it. Expected values come from the 82077AA data sheet and the image's own pattern.
//   sim/fdc/run.sh [+seed=N]      prints FAIL lines, then "tb_fdc: PASS" or "tb_fdc: FAIL (n)"
`timescale 1ns/1ps
module tb;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;
wire sd_clk, sd_cmd; wire [3:0] sd_dat;
pullup (sd_cmd); pullup (sd_dat[0]); pullup (sd_dat[1]); pullup (sd_dat[2]); pullup (sd_dat[3]);

reg  [2:0] a = 0; reg wr = 0, rd = 0; reg [7:0] wd = 0; wire [7:0] q;
wire irq, dreq, dack, dtc; wire [7:0] dw, dr;
reg  cp_write = 0, cp_read = 0, cp_a2 = 0; reg [31:0] cp_wd = 0; wire [31:0] cp_rd;
wire f_ok, f_pres; wire [7:0] f_cur; wire f_ins, tb_rd; wire [9:0] tb_a; wire [31:0] mn_tq;
reg  menu = 0, mn_ld = 0, mn_none = 0; reg [7:0] mn_idx = 0;
wire go, dir, done, err, use_, we; wire [31:0] lba, bwd, bq; wire [6:0] ba;
fdc #(.CLK_HZ(100_000_000), .US(1)) dut (.clk(clk), .rst_n(rst_n), .a(a), .wr(wr), .rd(rd), .wdata(wd), .rdata(q), .irq(irq),
    .dreq(dreq), .dack(dack), .dtc(dtc), .dma_rd(dr), .dma_wd(dw), .f_ok(f_ok), .f_pres(f_pres), .f_idx(f_cur[4:0]), .f_ins(f_ins),
    .tb_busy(menu), .tb_rd(tb_rd), .tb_a(tb_a), .tb_q(mn_tq), .bx_go(go), .bx_dir(dir), .bx_lba(lba), .bx_done(done), .bx_err(err),
    .bf_use(use_), .bf_a(ba), .bf_we(we), .bf_wd(bwd), .bf_q(bq));
wire [15:0] retr;
ide_sd #(.CLK_HZ(100_000_000), .SD_TO_RD(25'd400_000)) drv (.clk(clk), .rst_n(rst_n), .irq(), .io_address(1'b0), .io_byteenable(4'd0), .io_read(1'b0),
    .io_readdata(), .io_write(1'b0), .io_writedata(32'd0), .ide_3f6_read(1'b0), .ide_3f6_readdata(), .ide_3f6_write(1'b0),
    .ide_3f6_writedata(8'd0), .mgmt_address(3'd0), .mgmt_write(1'b0), .mgmt_writedata(32'd0), .cp_write(cp_write), .cp_read(cp_read),
    .cp_a2(cp_a2), .cp_a3(1'b1), .cp_wd(cp_wd), .cp_rd(cp_rd), .mn_ta(tb_rd && !menu ? { 3'b001, tb_a } : 13'd5), .mn_tq(mn_tq),
    .mn_ld(mn_ld), .mn_none(mn_none), .mn_idx(mn_idx), .mn_ok(), .mn_present(), .mn_cur(), .mn_fd(1'b1), .mf_ok(f_ok), .mf_present(f_pres), .mf_cur(f_cur),
    .fx_ins(f_ins), .fx_go(go), .fx_dir(dir), .fx_lba(lba), .fx_done(done), .fx_err(err), .fx_use(use_), .fx_we(we), .fx_a(ba),
    .fx_wd(bwd), .fx_q(bq), .stat_retries(retr), .stat_slow(), .cd_l(), .cd_r(), .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat));
sd_card_model #(.MEM_BYTES(8*1024*1024), .VERBOSE(0)) card (.sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat));

// ---- the DMA controller and a memory behind it
reg  [4:0] da = 0; reg ds = 0, dp = 0, dwr = 0; reg [7:0] dwd = 0;
wire [31:0] ma; wire mr, mw; wire [7:0] mwd; reg [7:0] mrd = 0; reg mrv = 0; reg [2:0] mwt = 0;
wire mwait = (mr || mw) && mwt != 0;
reg  [7:0] mem [0:65535];
always @(posedge clk) begin
    mrv <= 0; if (mr || mw) mwt <= mwt - 1; if (!(mr || mw) || mwt == 0) mwt <= $random;
    if (mr && !mwait) begin mrd <= mem[ma[15:0]]; mrv <= 1; end
    if (mw && !mwait) begin mem[ma[15:0]] <= mwd; if (ma[31:16] != 16'h0002) begin $display("FAIL DMA page %h", ma); fails = fails + 1; end end
end
dma8237 dma (.clk(clk), .rst_n(rst_n), .a(da), .s_sel(ds), .m_sel(1'b0), .p_sel(dp), .wr(dwr), .rd(1'b0), .wdata(dwd), .rdata(),
    .b_address(ma), .b_read(mr), .b_write(mw), .b_writedata(mwd), .b_waitrequest(mwait), .b_readdatavalid(mrv), .b_readdata(mrd),
    .w_address(), .w_read(), .w_write(), .w_writedata(), .w_waitrequest(1'b0), .w_readdatavalid(1'b0), .w_readdata(16'd0),
    .dreq1(1'b0), .dack1(), .dack_data8(dr), .dev_data8(8'd0), .dreq5(1'b0), .dack5(), .dack_data16(), .dev_data16(16'd0),
    .dreq2(dreq), .dack2(dack), .dtc2(dtc), .dev_data2(dw));

integer fails = 0, i, j, k, n;
task fail(input [8*60-1:0] w); begin fails = fails + 1; $display("FAIL %0s (t=%0t)", w, $time); end endtask
task o(input [2:0] r, input [7:0] v); begin @(negedge clk) begin a = r; wd = v; wr = 1; end @(negedge clk) wr = 0; repeat (3) @(negedge clk); end endtask
task in(input [2:0] r, output [7:0] v); begin @(negedge clk) begin a = r; rd = 1; end @(negedge clk) begin rd = 0; v = q; end repeat (3) @(negedge clk); end endtask
task dm(input pg, input [4:0] r, input [7:0] v); begin @(negedge clk) begin da = r; ds = !pg; dp = pg; dwd = v; dwr = 1; end @(negedge clk) begin dwr = 0; ds = 0; dp = 0; end end endtask
task cpw(input a2, input [31:0] v); begin @(negedge clk) begin cp_a2 = a2; cp_wd = v; cp_write = 1; end @(negedge clk) cp_write = 0; end endtask
reg [7:0] v, res [0:15], ex [0:15];
integer to;
task pb(input [7:0] b);                                  // a byte to the controller, as a driver: RQM and not DIO
    begin
        to = 0; in(4, v); while ((v & 8'hC0) != 8'h80 && to < 20000) begin in(4, v); to = to + 1; end
        if (to == 20000) fail("no RQM for a command byte"); o(5, b);
    end
endtask
integer nr;
task rs;                                                 // all result bytes
    begin
        nr = 0; to = 0; in(4, v);
        while ((v & 8'h10) != 0 && to < 20000 && nr < 16) begin
            if ((v & 8'hC0) == 8'hC0) begin in(5, res[nr]); nr = nr + 1; end
            in(4, v); to = to + 1;
        end
        if (to == 20000) fail("the result phase does not end");
    end
endtask
task wirq; begin to = 0; while (!irq && to < 8000000) begin @(negedge clk); to = to + 1; end if (!irq) fail("no interrupt"); end endtask
task sdma(input [7:0] mode, input [15:0] ad, input [15:0] len);
    begin dm(0, 10, 6); dm(0, 12, 0); dm(0, 11, mode); dm(0, 4, ad[7:0]); dm(0, 4, ad[15:8]); dm(0, 5, len - 1); dm(0, 5, (len - 1) >> 8); dm(1, 1, 2); dm(0, 10, 2); end
endtask
task rw(input [7:0] c, input integer cy, input integer h, input integer r, input integer eot);
    begin pb(c); pb(h * 4); pb(cy); pb(h); pb(r); pb(2); pb(eot); pb(8'h1B); pb(8'hFF); end
endtask
task want(input [7:0] s0, input [7:0] s1, input [7:0] s2, input integer c, input integer h, input integer r, input [8*40-1:0] w);
    begin
        rs; if (irq) fail("the interrupt stays after the result");
        if (nr != 7 || res[0] !== s0 || res[1] !== s1 || res[2] !== s2 || (c >= 0 && (res[3] !== c || res[4] !== h || res[5] !== r || res[6] !== 2))) begin
            fail(w); $display("     %0d bytes: %h %h %h  C %0d H %0d R %0d N %0d", nr, res[0], res[1], res[2], res[3], res[4], res[5], res[6]);
        end
    end
endtask
task seek(input [7:0] cy); begin pb(8'h0F); pb(0); pb(cy); wirq; pb(8); rs; if (nr != 2 || res[0] !== 8'h20 || res[1] !== cy) fail("SEEK / SENSE INTERRUPT"); end endtask

// the image: 2880 blocks in 3 extents, out of order on the card; a write protected one of 720 KB
function integer cb(input integer b); cb = b < 700 ? 9000 + b : b < 1500 ? 3000 + b - 700 : 5000 + b - 1500; endfunction
function [7:0] pat(input integer b, input integer j); pat = (b * 37) ^ (b >> 5) ^ (j * 5) ^ (j >> 8); endfunction
task slot(input integer s, input [31:0] fl, input [31:0] sz, input [31:0] geo, input integer e1, input integer e2, input integer c0, input integer c1, input integer c2);
    begin
        cpw(0, 32'h10000 + 1024 + s * 32); for (i = 0; i < 16; i = i + 1) cpw(1, i == 0 ? "KSID" : 0);
        cpw(1, fl); cpw(1, sz); cpw(1, geo); cpw(1, e1 << 16); cpw(1, e2); cpw(1, 0); cpw(1, 0);
        cpw(1, c0); cpw(1, c1); cpw(1, c2); for (i = 0; i < 6; i = i + 1) cpw(1, 0);
    end
endtask
task rdchk(input integer cy, input integer h, input integer r, input integer cnt, input [8*40-1:0] w);   // cnt sectors by DMA, MT
    integer b;
    begin
        b = (cy * 2 + h) * 18 + r - 1; for (i = 0; i < cnt * 512 + 8; i = i + 1) mem[4096 + i] = 8'hEE;
        sdma(8'h46, 4096, cnt * 512); rw(8'hE6, cy, h, r, 18); wirq;
        n = (h * 18 + r - 1) + cnt;                       // the next sector
        want((n > 18 || (h == 1)) ? 8'h04 : 8'h00, 0, 0, -1, 0, 0, w);
        k = 0; for (i = 0; i < cnt * 512; i = i + 1) if (mem[4096 + i] !== ((wrt[b + i / 512]) ? 8'(i * 3 + b) : pat(b + i / 512, i % 512))) k = k + 1;
        if (k != 0 || mem[4096 + cnt * 512] !== 8'hEE) begin fail(w); $display("     %0d wrong bytes", k); end
    end
endtask
reg wrt [0:2879];
integer seed;
initial begin
    if (!$value$plusargs("seed=%d", seed)) seed = 1; n = $random(seed);
    for (i = 0; i < 2880; i = i + 1) wrt[i] = 0;
    #1; for (i = 0; i < 2880; i = i + 1) for (j = 0; j < 512; j = j + 1) card.mem[cb(i) * 512 + j] = pat(i, j);
    repeat (10) @(negedge clk); rst_n = 1;
    in(4, v); if (v !== 8'h00) fail("MSR while held in reset"); in(7, v); if (!v[7]) fail("DIR: no disk, no change bit");
    slot(0, 3, 2880, { 2'd0, 6'd18, 8'd2, 16'd80 }, 700, 1500, 9000, 3000, 5000);
    slot(1, 32'h04000001, 1440, { 2'd0, 6'd9, 8'd2, 16'd80 }, 0, 0, 9000, 0, 0);
    cpw(0, 32'h20000); cpw(1, 8);                         // tables complete
    // ---- 1. reset: an interrupt, four SENSE INTERRUPTs, then 80h
    o(2, 8'h1C); wirq;
    for (k = 0; k < 4; k = k + 1) begin pb(8); rs; if (nr != 2 || res[0] !== 8'hC0 + k || res[1] !== 0) fail("1 polling"); end
    pb(8); rs; if (nr != 1 || res[0] !== 8'h80) fail("1 SENSE INTERRUPT with none"); if (irq) fail("1 irq");
    pb(8'h10); rs; if (nr != 1 || res[0] !== 8'h90) fail("1 VERSION");
    pb(8'h1E); rs; if (nr != 1 || res[0] !== 8'h80) fail("1 invalid command");
    pb(3); pb(8'hDF); pb(2); o(7, 0);
    // ---- 2. no disk, then one put in: change bit until a step
    pb(8'h07); pb(0); wirq; pb(8); rs; if (res[0] !== 8'h20 || res[1] !== 0) fail("2 RECALIBRATE");
    sdma(8'h46, 4096, 512); rw(8'hE6, 0, 0, 1, 18); wirq; want(8'h40, 1, 0, -1, 0, 0, "2 read without a disk");
    cpw(0, 32'h50001); cpw(1, 32'h0010); repeat (400) @(negedge clk);
    in(7, v); if (!v[7]) fail("2 no change bit"); seek(1); in(7, v); if (v[7]) fail("2 the change bit stays after a step");
    pb(4); pb(0); rs; if (nr != 1 || res[0] !== 8'h28) fail("2 SENSE DRIVE STATUS"); seek(0); pb(4); pb(4); rs; if (res[0] !== 8'h3C) fail("2 track 0");
    // ---- 3. reads: one sector, a track, over the head and the extents (blocks 700 = 19/0/17, 1500 = 41/1/7)
    rdchk(0, 0, 1, 1, "3 the boot sector"); rdchk(0, 0, 1, 36, "3 a cylinder"); seek(19); rdchk(19, 0, 15, 6, "3 over extents");
    seek(41); rdchk(41, 1, 5, 5, "3 over extents 2"); rdchk(41, 0, 17, 4, "3 over the head"); seek(79); rdchk(79, 1, 18, 1, "3 the last sector");
    sdma(8'h46, 4096, 100); rw(8'hE6, 79, 0, 3, 18); wirq; want(0, 0, 0, 79, 0, 4, "3 a short DMA");
    sdma(8'h46, 4096, 2048); rw(8'h46, 79, 0, 17, 18); wirq; want(8'h40, 8'h80, 0, 80, 0, 1, "3 past the end of the track");
    // ---- 4. errors
    rw(8'hE6, 78, 0, 1, 18); wirq; want(8'h40, 4, 8'h10, -1, 0, 0, "4 wrong cylinder"); rw(8'hE6, 79, 0, 19, 19); wirq; want(8'h40, 4, 0, -1, 0, 0, "4 no such sector");
    o(7, 2); repeat (4) @(negedge clk); pb(8'h4A); pb(0); wirq; want(8'h40, 1, 0, -1, 0, 0, "4 wrong data rate"); o(7, 0);
    pb(8'h4A); pb(4); wirq; want(8'h04, 0, 0, -1, 0, 0, "4 READ ID"); if (res[3] !== 79 || res[4] !== 1 || res[5] < 1 || res[5] > 18) fail("4 READ ID's ID");
    // ---- 5. write, read back; a format; a card error
    seek(41); for (i = 0; i < 6 * 512; i = i + 1) mem[4096 + i] = i * 3 + 1496; sdma(8'h4A, 4096, 6 * 512); rw(8'hC5, 41, 1, 3, 18); wirq;
    want(4, 0, 0, 41, 1, 9, "5 write"); for (i = 1496; i < 1502; i = i + 1) wrt[i] = 1; rdchk(41, 1, 3, 6, "5 read back");
    for (i = 0; i < 6; i = i + 1) wrt[1496 + i] = 0; rdchk(41, 1, 9, 2, "5 the sectors after"); rdchk(41, 1, 1, 2, "5 the sectors before");
    for (i = 0; i < 18; i = i + 1) begin mem[8192 + 4 * i] = 41; mem[8193 + 4 * i] = 0; mem[8194 + 4 * i] = 18 - i; mem[8195 + 4 * i] = 2; end
    sdma(8'h4A, 8192, 72); pb(8'h4D); pb(0); pb(2); pb(18); pb(8'h54); pb(8'hF6); wirq; want(0, 0, 0, -1, 0, 0, "5 FORMAT TRACK");
    sdma(8'h46, 4096, 18 * 512); rw(8'h46, 41, 0, 1, 18); wirq; want(0, 0, 0, 42, 0, 1, "5 read the formatted track"); k = 0;
    for (i = 0; i < 18 * 512; i = i + 1) if (mem[4096 + i] !== 8'hF6) k = k + 1; if (k != 0) fail("5 the formatted track");
    seek(40); rdchk(40, 1, 18, 1, "5 the track before");
    // ---- 6. programmed I/O: a sector with an interrupt per byte; no terminal count: EN
    pb(3); pb(8'hDF); pb(3); rw(8'h46, 40, 0, 18, 18); k = 0;
    for (j = 0; j < 512; j = j + 1) begin wirq; in(4, v); if (v !== 8'hF0) k = k + 1; in(5, v); if (v !== pat(80 * 18 + 17, j)) k = k + 1; end
    wirq; if (k != 0) fail("6 programmed I/O"); want(8'h40, 8'h80, 0, 41, 0, 1, "6 its end"); pb(3); pb(8'hDF); pb(2);
    // ---- 7. the other disk while running (the menu): change bit, geometry, write protection, rate; the menu holding the table
    menu = 1; @(negedge clk) begin mn_ld = 1; mn_idx = 1; end @(negedge clk) mn_ld = 0; in(7, v); if (!v[7]) fail("7 no change bit"); pb(7); pb(0); wirq; pb(8); rs;
    o(7, 2); sdma(8'h46, 4096, 1024); rw(8'hE6, 0, 1, 9, 9); repeat (20000) @(negedge clk); if (irq) fail("7 read while the menu had the table"); menu = 0; wirq;
    want(8'h44, 8'h80, 0, -1, 0, 0, "7 end of a 720 KB track"); k = 0; for (i = 0; i < 512; i = i + 1) if (mem[4096 + i] !== pat(17, i)) k = k + 1; if (k != 0) fail("7 720 KB data");
    sdma(8'h4A, 4096, 512); rw(8'hC5, 0, 0, 1, 9); wirq; want(8'h40, 2, 0, -1, 0, 0, "7 write protected"); pb(4); pb(0); rs; if (res[0] !== 8'h78) fail("7 ST3 WP");
    // ---- 8. implied seek, DUMPREG, LOCK over a software reset
    @(negedge clk) begin mn_ld = 1; mn_idx = 0; end @(negedge clk) mn_ld = 0; o(7, 0); pb(8'h13); pb(0); pb(8'h57); pb(0); rdchk(30, 1, 4, 3, "8 implied seek");
    pb(8'h94); rs; if (res[0] !== 8'h10) fail("8 LOCK"); o(4, 8'h80); repeat (400) @(negedge clk); if (irq) fail("8 polling off: an interrupt");
    pb(8'h0E); rs; if (nr != 10 || res[0] !== 0 || res[4] !== 8'hDF || res[7][7] !== 1 || res[8] !== 8'h57) begin fail("8 DUMPREG"); $display("     %0d: %h %h %h %h", nr, res[0], res[4], res[7], res[8]); end
    // ---- 9. a reset in the middle of a read, then all is well
    sdma(8'h46, 4096, 9216); rw(8'hE6, 5, 0, 1, 18); repeat (30000) @(negedge clk); o(2, 8'h18); o(2, 8'h1C); repeat (400) @(negedge clk); repeat (60000) @(negedge clk);
    rdchk(6, 0, 2, 2, "9 after a reset"); 
    // ---- 10. random reads
    for (n = 0; n < 25; n = n + 1) begin : rnd integer cy, h, r, c, m; cy = $urandom % 80; h = $urandom % 2; r = 1 + $urandom % 18; m = (h ? 0 : 18) + 19 - r; c = 1 + $urandom % (m > 12 ? 12 : m);
        if (cy != 41) rdchk(cy, h, r, c, "10 random"); end
    if (retr != 0) fail("card retries"); if (fails == 0) $display("tb_fdc: PASS"); else $display("tb_fdc: FAIL (%0d)", fails);
    $finish;
end
initial begin #1_500_000_000 $display("tb_fdc: FAIL (timeout)"); $finish; end
endmodule
