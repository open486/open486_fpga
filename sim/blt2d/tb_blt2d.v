// tb_blt2d: blt2d against a reference model. A 64 KB framebuffer model takes the master's writes (random
// waitrequest); each test fills a rectangle and compares every byte with the expected picture.
`timescale 1ns/1ps
module tb_blt2d;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
reg  [15:0] io_address; reg io_write = 0, io_read = 0; reg [31:0] io_writedata; reg [3:0] io_be = 4'hF;
wire [31:0] io_readdata; wire sel;
wire [31:0] m_address; wire [3:0] m_be; wire [2:0] m_bc; wire m_write, m_read; wire [31:0] m_wd; wire busy;
reg  wait_r = 0; reg rvalid = 0; reg [31:0] rdata = 0;
reg mb_write = 0; reg [8:0] mb_a = 0; reg [3:0] mb_be = 0; reg [31:0] mb_wdata = 0;
`ifdef SLICE      // (-DSLICE: the master through avm_slice2, as in pc_soc)
wire [31:0] d_address; wire [3:0] d_be; wire [2:0] d_bc; wire d_write, d_read; wire [31:0] d_wd; wire d_wait, d_pend;
avm_slice2 #(.AW(32), .DW(32), .BW(3)) sl(.clk(clk), .rst_n(rst_n),
    .m_address(d_address), .m_byteenable(d_be), .m_burstcount(d_bc), .m_read(d_read), .m_write(d_write), .m_writedata(d_wd), .m_waitrequest(d_wait),
    .s_address(m_address), .s_byteenable(m_be), .s_burstcount(m_bc), .s_read(m_read), .s_write(m_write), .s_writedata(m_wd), .s_waitrequest(wait_r), .pend(d_pend));
blt2d #(.COPY(1), .EXPAND(1), .PAGED(1)) dut(.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_be), .io_read(io_read), .io_write(io_write), .io_wack(1'b1),
          .io_writedata(io_writedata), .io_readdata(io_readdata), .sel(sel),
          .m_address(d_address), .m_byteenable(d_be), .m_burstcount(d_bc), .m_write(d_write), .m_writedata(d_wd),
          .m_read(d_read), .m_waitrequest(d_wait), .m_pend(d_pend), .m_readdatavalid(rvalid), .m_readdata(rdata), .busy(busy),
`else
blt2d #(.COPY(1), .EXPAND(1), .PAGED(1)) dut(.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_be), .io_read(io_read), .io_write(io_write), .io_wack(1'b1),
          .io_writedata(io_writedata), .io_readdata(io_readdata), .sel(sel),
          .m_address(m_address), .m_byteenable(m_be), .m_burstcount(m_bc), .m_write(m_write), .m_writedata(m_wd),
          .m_read(m_read), .m_waitrequest(wait_r), .m_pend(1'b0), .m_readdatavalid(rvalid), .m_readdata(rdata), .busy(busy),
`endif
          .mm_write(1'b0), .mm_ra(3'd0), .mm_be(4'd0), .mm_wdata(32'd0), .mm_rdata(),
          .mb_write(mb_write), .mb_a(mb_a), .mb_be(mb_be), .mb_wdata(mb_wdata));
`ifdef EQ         // (-DEQ: a second blitter, blt2d_old = an earlier blt2d.v renamed, on the same inputs: every output
                  //  compared each clock - for rewrites that must not change a cycle)
wire [31:0] o_address, o_wd, o_rd; wire [3:0] o_be; wire [2:0] o_bc; wire o_write, o_read, o_busy, o_sel;
blt2d_old #(.COPY(1), .EXPAND(1), .PAGED(1)) old(.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_be), .io_read(io_read), .io_write(io_write), .io_wack(1'b1),
          .io_writedata(io_writedata), .io_readdata(o_rd), .sel(o_sel),
          .m_address(o_address), .m_byteenable(o_be), .m_burstcount(o_bc), .m_write(o_write), .m_writedata(o_wd),
          .m_read(o_read), .m_waitrequest(wait_r), .m_pend(1'b0), .m_readdatavalid(rvalid), .m_readdata(rdata), .busy(o_busy),
          .mm_write(1'b0), .mm_ra(3'd0), .mm_be(4'd0), .mm_wdata(32'd0), .mm_rdata(),
          .mb_write(mb_write), .mb_a(mb_a), .mb_be(mb_be), .mb_wdata(mb_wdata));
integer eq_errs = 0, eq_cyc = 0;
always @(posedge clk) if (rst_n) begin
    eq_cyc = eq_cyc + 1;
    if ({ m_write, m_read, busy } !== { o_write, o_read, o_busy } ||
        ((m_write || m_read) && { m_address, m_be, m_bc } !== { o_address, o_be, o_bc }) ||
        (m_write && m_wd !== o_wd) || io_readdata !== o_rd) begin
        eq_errs = eq_errs + 1;
        if (eq_errs < 10) $display("EQ MISMATCH t=%0t new w%b r%b b%b %h %h %h  old w%b r%b b%b %h %h %h", $time,
            m_write, m_read, busy, m_address, m_be, m_wd, o_write, o_read, o_busy, o_address, o_be, o_wd);
    end
end
`endif
reg [7:0] fb [0:262143], ref_fb [0:262143];
reg [7:0] ram [0:1048575];                      // system RAM at 00100000h (paged copies' source)
integer ptab [0:511];                           // page n of the virtual source -> its RAM frame (0-255)
integer i, errs = 0, beats = 0, cyc = 0;
// reads: a burst request is taken, then its beats come back after a delay (one burst at a time, like pc_bus)
integer rq_beats = 0, rq_delay = 0; reg [31:0] rq_addr;
always @(posedge clk) begin
    rvalid <= 1'b0;
    if (rq_beats > 0) begin
        if (rq_delay > 0) rq_delay = rq_delay - 1;
        else begin
            rvalid <= 1'b1;
            if (rq_addr[31:28] == 4'hE)
                rdata <= { fb[{rq_addr[17:2], 2'b11}], fb[{rq_addr[17:2], 2'b10}], fb[{rq_addr[17:2], 2'b01}], fb[{rq_addr[17:2], 2'b00}] };
            else begin                                 // (system RAM: the paged source)
                if (rq_addr[31:20] != 12'h001) begin $display("BAD RAM READ %h", rq_addr); errs = errs + 1; end
                rdata <= { ram[{rq_addr[19:2], 2'b11}], ram[{rq_addr[19:2], 2'b10}], ram[{rq_addr[19:2], 2'b01}], ram[{rq_addr[19:2], 2'b00}] };
            end
            rq_addr = rq_addr + 4; rq_beats = rq_beats - 1;
        end
    end
    if (m_read && !wait_r) begin
        if (rq_beats != 0) begin $display("READ WHILE BUSY"); errs = errs + 1; end
        if (m_address[3:0] != 0 || m_bc != 4) begin $display("BAD READ %h %0d", m_address, m_bc); errs = errs + 1; end
        rq_addr = m_address; rq_beats = m_bc; rq_delay = 5 + ($random & 7);
    end
    wait_r <= ($random & 3) == 0 || rq_beats != 0;
    if (m_write && !wait_r) begin
        beats = beats + 1;
        if (m_address[31:18] != 14'h3800) begin $display("BAD ADDRESS %h", m_address); errs = errs + 1; end
        if (m_be == 4'd0) begin $display("EMPTY WRITE BEAT %h", m_address); errs = errs + 1; end
        for (i = 0; i < 4; i = i + 1) if (m_be[i]) fb[{m_address[17:2], 2'b00} + i] = m_wd[i*8 +: 8];
    end
end
reg bytewise = 0;
task wr(input [15:0] a, input [31:0] d);
    integer k;
    begin
        if (!bytewise) begin
            @(negedge clk); io_address = a; io_writedata = d; io_be = 4'hF; io_write = 1; @(negedge clk); io_write = 0;
        end else for (k = 3; k >= 0; k = k - 1) begin      // (CMD: its low byte last - that starts it)
            @(negedge clk); io_address = a; io_writedata = (d & (32'hFF << (8*k))) | (32'hA5A5A5A5 & ~(32'hFF << (8*k)));
            io_be = 4'b0001 << k; io_write = 1; @(negedge clk); io_write = 0;
        end
    end
endtask
task fill(input [23:0] dst, input [15:0] pitch, input [15:0] w, input [15:0] h, input [15:0] col, input b16);
    integer x, y, n;
    begin
        wr(16'h2A4, dst); wr(16'h2AC, pitch); wr(16'h2B0, {h, w}); wr(16'h2B4, col);
        wr(16'h2A0, {29'd0, b16, 2'd1});
        for (y = 0; y < h; y = y + 1) for (x = 0; x < w; x = x + 1)
            if (b16) begin ref_fb[dst + y*pitch + 2*x] = col[7:0]; ref_fb[dst + y*pitch + 2*x + 1] = col[15:8]; end
            else ref_fb[dst + y*pitch + x] = col[7:0];
        n = 0; @(negedge clk);
        while (busy) begin @(negedge clk); n = n + 1; end
        $display("fill dst %h pitch %0d %0dx%0d bpp%0d: %0d cycles", dst, pitch, w, h, b16 ? 16 : 8, n);
    end
endtask
reg [7:0] tmp [0:262143];
task copy(input [23:0] dst, input [23:0] src, input [15:0] pitch, input [15:0] w, input [15:0] h, input b16);
    integer x, y, n, bw;
    begin
        wr(16'h2A4, dst); wr(16'h2A8, src); wr(16'h2AC, {pitch, pitch}); wr(16'h2B0, {h, w});
        wr(16'h2A0, {29'd0, b16, 2'd2});
        bw = b16 ? 2*w : w;
        for (y = 0; y < h; y = y + 1) for (x = 0; x < bw; x = x + 1) tmp[y*bw + x] = ref_fb[src + y*pitch + x];
        for (y = 0; y < h; y = y + 1) for (x = 0; x < bw; x = x + 1) ref_fb[dst + y*pitch + x] = tmp[y*bw + x];
        n = 0; @(negedge clk);
        while (busy && n < 2000000) begin @(negedge clk); n = n + 1; end
        $display("copy dst %h src %h pitch %0d %0dx%0d bpp%0d: %0d cycles (%0d bytes)", dst, src, pitch, w, h, b16 ? 16 : 8, n, bw*h);
    end
endtask
// paged copy (PAGED): the source at virtual offset voff in pages ptab[], pitch spitch; page table written into the
// bit buffer (entry n = 00100000h + frame * 4096)
task pcopy(input [23:0] dst, input [23:0] voff, input [15:0] dpitch, input [15:0] spitch, input [15:0] w, input [15:0] h,
           input b16, input integer npages);
    integer x, y, n, bw, va, k;
    begin
        for (k = 0; k < npages; k = k + 1) begin
            @(negedge clk); mb_a = k; mb_be = 4'hF; mb_wdata = 32'h00100000 + ptab[k] * 4096; mb_write = 1; @(negedge clk); mb_write = 0;
        end
        wr(16'h2A4, dst); wr(16'h2A8, voff); wr(16'h2AC, {spitch, dpitch}); wr(16'h2B0, {h, w});
        wr(16'h2A0, {27'd0, 1'b1, 1'b0, b16, 2'd2});
        bw = b16 ? 2*w : w;
        for (y = 0; y < h; y = y + 1) for (x = 0; x < bw; x = x + 1) begin
            va = voff + y*spitch + x;
            ref_fb[dst + y*dpitch + x] = ram[ptab[va / 4096] * 4096 + va % 4096];
        end
        n = 0; @(negedge clk);
        while (busy && n < 4000000) begin @(negedge clk); n = n + 1; end
        $display("paged copy dst %h voff %h pitch %0d/%0d %0dx%0d bpp%0d: %0d cycles (%0d bytes)", dst, voff, dpitch, spitch, w, h,
                 b16 ? 16 : 8, n, bw*h);
    end
endtask
// mono expand: the 2 KB bit buffer (model), written into the blitter's through the mb_* port
reg [7:0] mono [0:2047];
task mono_load(input integer nbytes, input integer bytewise_);
    integer k, j;
    begin
        for (k = 0; k < nbytes; k = k + 4)
            if (!bytewise_) begin
                @(negedge clk); mb_a = k / 4; mb_be = 4'hF; mb_wdata = { mono[k+3], mono[k+2], mono[k+1], mono[k] };
                mb_write = 1; @(negedge clk); mb_write = 0;
            end else for (j = 0; j < 4; j = j + 1) begin
                @(negedge clk); mb_a = k / 4; mb_be = 4'b0001 << j; mb_wdata = $random;
                mb_wdata[8*j +: 8] = mono[k+j]; mb_write = 1; @(negedge clk); mb_write = 0;
            end
    end
endtask
integer ex_beats_total = 0, ex_cyc_total = 0;
task expand(input [23:0] dst, input [15:0] pitch, input [15:0] w, input [15:0] h, input [15:0] fg, input [15:0] bg,
            input b16, input opq, input [13:0] src, input [15:0] mstride, input integer nbytes);
    integer x, y, n, ba, bit_, b0;
    begin
        mono_load(nbytes, $random & 1);
        wr(16'h2A4, dst); wr(16'h2A8, src); wr(16'h2AC, {mstride, pitch}); wr(16'h2B0, {h, w}); wr(16'h2B4, fg);
        wr(16'h2B8, bg);
        b0 = beats;
        wr(16'h2A0, {28'd0, opq, b16, 2'd3});
        for (y = 0; y < h; y = y + 1) for (x = 0; x < w; x = x + 1) begin
            ba = src + y * mstride * 8 + x;
            bit_ = (mono[ba >> 3] >> (7 - (ba & 7))) & 1;
            if (bit_ || opq) begin
                if (b16) begin
                    ref_fb[dst + y*pitch + 2*x] = bit_ ? fg[7:0] : bg[7:0]; ref_fb[dst + y*pitch + 2*x + 1] = bit_ ? fg[15:8] : bg[15:8];
                end else ref_fb[dst + y*pitch + x] = bit_ ? fg[7:0] : bg[7:0];
            end
        end
        n = 0; @(negedge clk);
        while (busy && n < 2000000) begin @(negedge clk); n = n + 1; end
        ex_cyc_total = ex_cyc_total + n; ex_beats_total = ex_beats_total + beats - b0;
        if (verbose) $display("expand dst %h pitch %0d %0dx%0d bpp%0d %s src %0d stride %0d: %0d cycles, %0d beats", dst, pitch, w, h,
                 b16 ? 16 : 8, opq ? "opaque" : "transparent", src, mstride, n, beats - b0);
    end
endtask
reg verbose = 1;
integer t, rw, rh, rx0, rst_, rb16, rpitch, rdst, nb, ri;
task expand_random(input integer kind);          // kind 0: random bits, 1: sparse (text-like), 2: all ones / zeros
    begin
        rb16 = $random & 1;
        rw = 1 + ({$random} % (kind == 0 ? 300 : 64));
        rx0 = {$random} % 40;                         // the first pixel's bit in the row
        rst_ = (rx0 + rw + 7) / 8 + ({$random} % 4);    // source stride (bytes)
        rh = 1 + {$random} % 24;
        while (rh > 1 && rh * rst_ > 2048) rh = rh - 1;
        while (rst_ > 2047 || rh * rst_ > 2048) begin rw = rw / 2 + 1; rst_ = (rx0 + rw + 7) / 8; end
        rpitch = rb16 ? 1280 + 2 * ({$random} % 256) : 640 + ({$random} % 512);
        rdst = {$random} % (262144 - rpitch * (rh + 1) - 2048);
        if (rb16) rdst = rdst & ~1;
        nb = rh * rst_;
        for (ri = 0; ri < 2048; ri = ri + 1)
            mono[ri] = kind == 0 ? $random : kind == 1 ? (($random & 3) == 0 ? $random : 8'h00) : (($random & 1) ? 8'hFF : 8'h00);
        expand(rdst, rpitch, rw, rh, $random, $random, rb16, $random & 1, rx0, rst_, (nb + 3) & ~3);
    end
endtask
initial begin
    for (i = 0; i < 262144; i = i + 1) begin fb[i] = i[7:0] ^ 8'h5A; ref_fb[i] = i[7:0] ^ 8'h5A; end
    io_address = 0; io_writedata = 0;
    repeat(3) @(negedge clk); rst_n = 1;
    @(negedge clk); io_address = 16'h2A0; #1;
    if (io_readdata[31:16] != 16'h2D42) begin $display("ID wrong: %h", io_readdata); errs = errs + 1; end
    fill(24'h000000, 16'd1280, 16'd640, 16'd3, 16'hF81F, 1);     // whole rows, 16 bpp
    fill(24'h001003, 16'd256, 16'd7, 16'd5, 16'h00AB, 0);        // odd start / width, 8 bpp
    fill(24'h002002, 16'd320, 16'd1, 16'd4, 16'h1234, 1);        // one 16-bit pixel per row, upper half
    fill(24'h003001, 16'd100, 16'd2, 16'd3, 16'h00CD, 0);        // inside one dword
    fill(24'h004003, 16'd64, 16'd1, 16'd1, 16'h00EF, 0);         // one byte
    bytewise = 1;
    fill(24'h005006, 16'd1024, 16'd33, 16'd9, 16'h7E0F, 1);      // misaligned 16 bpp (registers written bytewise)
    fill(24'h008000, 16'd2048, 16'd1024, 16'd2, 16'h0042, 0);    // long rows
    bytewise = 0;
    copy(24'h000100, 24'h000000, 16'd1280, 16'd200, 16'd6, 1);  // down 0 rows, right 256 bytes (overlap, back)
    copy(24'h010000, 24'h010506, 16'd1280, 16'd77, 16'd5, 1);   // left (overlap, forward), misaligned
    copy(24'h012003, 24'h014001, 16'd640, 16'd301, 16'd3, 0);    // 8 bpp, different alignments, wide (2 chunks)
    copy(24'h016000 + 1280, 24'h016000, 16'd1280, 16'd100, 16'd8, 1);   // one row down (overlap, back)
    copy(24'h018000, 24'h018000 + 2*1280 + 6, 16'd1280, 16'd130, 16'd6, 1);  // two rows up, left (forward)
    copy(24'h01C001, 24'h01C002, 16'd512, 16'd1, 16'd4, 0);      // one byte
    copy(24'h00C000, 24'h00D005, 16'd2048, 16'd1000, 16'd2, 0);  // long rows (4 chunks), 8 bpp
    // paged copies from system RAM: scattered frames (a shuffled 0-255), odd offsets / pitches, up to 640x480x16
    for (i = 0; i < 1048576; i = i + 1) ram[i] = $random;
    for (i = 0; i < 256; i = i + 1) ptab[i] = i;
    for (i = 255; i > 0; i = i - 1) begin : shuf
        integer j, tq; j = $unsigned($random) % (i + 1); tq = ptab[i]; ptab[i] = ptab[j]; ptab[j] = tq; end
    for (i = 256; i < 512; i = i + 1) ptab[i] = ptab[i - 256];
    pcopy(24'h020000, 24'h000000, 16'd1280, 16'd1280, 16'd640, 16'd4, 1, 8);       // aligned, whole rows
    pcopy(24'h024003, 24'h000FF7, 16'd1280, 16'd1282, 16'd33, 16'd9, 1, 8);        // across a page, odd offsets
    pcopy(24'h026001, 24'h003001, 16'd640, 16'd700, 16'd301, 16'd5, 0, 8);         // 8 bpp, 2 chunks a row
    pcopy(24'h028000, 24'h001FFF, 16'd1280, 16'd4096, 16'd1, 16'd6, 1, 16);        // one pixel a row, a page apart
    pcopy(24'h000000, 24'h000804, 16'd1280, 16'd1280, 16'd640, 16'd190, 1, 64);     // 237 KB: most of the screen
    for (t = 0; t < 40; t = t + 1) begin : prand
        integer pw, ph, pb, sp, vo;
        pb = $random & 1; pw = 1 + $unsigned($random) % 300; ph = 1 + $unsigned($random) % 12;
        sp = (pb ? 2*pw : pw) + ($unsigned($random) % 64); vo = $unsigned($random) % 40000;
        pcopy(24'h030000 + ($unsigned($random) % 4096), vo, 16'd1280, sp, pw, ph, pb, 32);
    end
    // mono expand: directed cases, then random rectangles
    for (i = 0; i < 2048; i = i + 1) mono[i] = $random;
    expand(24'h020000, 16'd1280, 16'd64, 16'd8, 16'hF800, 16'h001F, 1, 0, 14'd0, 16'd8, 64);      // aligned, transparent
    expand(24'h024000, 16'd1280, 16'd64, 16'd8, 16'h07E0, 16'h001F, 1, 1, 14'd0, 16'd8, 64);      // aligned, opaque
    expand(24'h028001, 16'd640, 16'd13, 16'd5, 16'h0033, 16'h00CC, 0, 1, 14'd5, 16'd3, 16);       // 8 bpp, odd start / bit
    expand(24'h02A003, 16'd640, 16'd1, 16'd3, 16'h0044, 16'h0055, 0, 1, 14'd31, 16'd5, 16);       // one pixel, bit 31
    expand(24'h02C002, 16'd1280, 16'd1, 16'd2, 16'h1234, 16'h5678, 1, 1, 14'd7, 16'd1, 4);        // one 16-bit pixel
    expand(24'h030002, 16'd1280, 16'd400, 16'd4, 16'hABCD, 16'h0F0F, 1, 0, 14'd3, 16'd51, 204);   // wide (13 dwords per row)
    expand(24'h034000, 16'd2048, 16'd1000, 16'd16, 16'h00E7, 16'h0011, 0, 1, 14'd9, 16'd128, 2048); // the whole buffer
    verbose = 0;
    for (t = 0; t < 600; t = t + 1) expand_random(t % 3);
    $display("random expands: %0d write beats in %0d cycles", ex_beats_total, ex_cyc_total);
    for (i = 0; i < 262144; i = i + 1) if (fb[i] !== ref_fb[i]) begin
        if (errs < 10) $display("MISMATCH at %h: %h expected %h", i, fb[i], ref_fb[i]); errs = errs + 1; end
`ifdef EQ
    $display("EQ: %0d clocks compared, %0d mismatches", eq_cyc, eq_errs);
    errs = errs + eq_errs;
`endif
    $display("%0d write beats; %s", beats, errs == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
