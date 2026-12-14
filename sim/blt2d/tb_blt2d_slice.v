// tb_blt2d: blt2d against a reference model. A 64 KB framebuffer model takes the master's writes (random
// waitrequest); each test fills a rectangle and compares every byte with the expected picture.
`timescale 1ns/1ps
module tb_blt2d_slice;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
reg  [15:0] io_address; reg io_write = 0, io_read = 0; reg [31:0] io_writedata; reg [3:0] io_be = 4'hF;
wire [31:0] io_readdata; wire sel;
wire [31:0] m_address; wire [3:0] m_be; wire [2:0] m_bc; wire m_write, m_read; wire [31:0] m_wd; wire busy;
wire [31:0] d_address; wire [3:0] d_be; wire [2:0] d_bc; wire d_write, d_read; wire [31:0] d_wd; wire d_wait, d_pend;
reg  wait_r = 0; reg rvalid = 0; reg [31:0] rdata = 0;
blt2d #(.COPY(1)) dut(.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_be), .io_read(io_read), .io_write(io_write), .io_wack(1'b1),
          .io_writedata(io_writedata), .io_readdata(io_readdata), .sel(sel),
          .m_address(d_address), .m_byteenable(d_be), .m_burstcount(d_bc), .m_write(d_write), .m_writedata(d_wd),
          .m_read(d_read), .m_waitrequest(d_wait), .m_pend(d_pend), .m_readdatavalid(rvalid), .m_readdata(rdata), .busy(busy),
          .mm_write(1'b0), .mm_ra(3'd0), .mm_be(4'd0), .mm_wdata(32'd0), .mm_rdata(),
          .mb_write(1'b0), .mb_a(9'd0), .mb_be(4'd0), .mb_wdata(32'd0));
avm_slice2 #(.AW(32), .DW(32), .BW(3)) sl(.clk(clk), .rst_n(rst_n),
    .m_address(d_address), .m_byteenable(d_be), .m_burstcount(d_bc), .m_read(d_read), .m_write(d_write), .m_writedata(d_wd), .m_waitrequest(d_wait),
    .s_address(m_address), .s_byteenable(m_be), .s_burstcount(m_bc), .s_read(m_read), .s_write(m_write), .s_writedata(m_wd), .s_waitrequest(wait_r), .pend(d_pend));
reg [7:0] fb [0:262143], ref_fb [0:262143];
integer i, errs = 0, beats = 0, cyc = 0;
// reads: a burst request is taken, then its beats come back after a delay (one burst at a time, like pc_bus)
integer rq_beats = 0, rq_delay = 0; reg [31:0] rq_addr;
always @(posedge clk) begin
    rvalid <= 1'b0;
    if (rq_beats > 0) begin
        if (rq_delay > 0) rq_delay = rq_delay - 1;
        else begin
            rvalid <= 1'b1;
            rdata <= { fb[{rq_addr[17:2], 2'b11}], fb[{rq_addr[17:2], 2'b10}], fb[{rq_addr[17:2], 2'b01}], fb[{rq_addr[17:2], 2'b00}] };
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
    for (i = 0; i < 262144; i = i + 1) if (fb[i] !== ref_fb[i]) begin
        if (errs < 10) $display("MISMATCH at %h: %h expected %h", i, fb[i], ref_fb[i]); errs = errs + 1; end
    $display("%0d write beats; %s", beats, errs == 0 ? "PASS" : "FAIL");
    $finish;
end
endmodule
