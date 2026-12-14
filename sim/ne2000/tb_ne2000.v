// ne2000.v test: MII transmit looped back to receive; the card driven through its I/O
// ports the way the NE2000 drivers do (reset, PROM read, init, remote DMA, transmit,
// receive ring with BNRY). Prints PASS / FAIL.
`timescale 1ns/1ps
module tb_ne2000;
reg clk = 0, mclk = 0, rst_n = 0;
always #10 clk = ~clk;                          // 50 MHz
always #20 mclk = ~mclk;                        // 25 MHz MII

reg  [15:0] io_address = 0;
reg  [3:0]  io_byteenable = 0;
reg         io_read = 0, io_write = 0;
reg  [31:0] io_writedata = 0;
wire        sel, rdv, irq;
wire [31:0] rdata;
wire        tx_en;
wire [3:0]  txd;
reg         loop_en = 1;

ne2000 dut (.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_byteenable),
    .io_read(io_read), .io_write(io_write), .io_writedata(io_writedata), .sel(sel),
    .io_readdatavalid(rdv), .io_readdata(rdata), .irq(irq),
    .mii_tx_clk(mclk), .mii_tx_en(tx_en), .mii_txd(txd),
    .mii_rx_clk(mclk), .mii_rx_dv(tx_en & loop_en), .mii_rx_er(1'b0), .mii_rxd(txd));

integer errors = 0;
localparam [15:0] B = 16'h0300;
localparam [47:0] MAC = 48'h02_41_52_54_59_01;

task outb(input [15:0] p, input [7:0] v);
    begin
        @(negedge clk);
        io_address = p & 16'hFFFC; io_byteenable = 4'b0001 << p[1:0];
        io_writedata = { 24'd0, v } << (8 * p[1:0]); io_write = 1;
        @(negedge clk); io_write = 0;
    end
endtask
task outw(input [15:0] p, input [15:0] v);
    begin
        @(negedge clk);
        io_address = p & 16'hFFFC; io_byteenable = 4'b0011; io_writedata = { 16'd0, v }; io_write = 1;
        @(negedge clk); io_write = 0;
    end
endtask
task inb(input [15:0] p, output [7:0] v);
    begin
        @(negedge clk);
        io_address = p & 16'hFFFC; io_byteenable = 4'b0001 << p[1:0]; io_read = 1;
        @(negedge clk); io_read = 0;
        while (!rdv) @(negedge clk);
        v = rdata >> (8 * p[1:0]);
    end
endtask
task inw(input [15:0] p, output [15:0] v);
    begin
        @(negedge clk);
        io_address = p & 16'hFFFC; io_byteenable = 4'b0011; io_read = 1;
        @(negedge clk); io_read = 0;
        while (!rdv) @(negedge clk);
        v = rdata[15:0];
    end
endtask

reg [7:0]  b;
reg [15:0] w;
reg [7:0]  frame [0:1599];
integer i, k, n, t;

task wait_isr(input [7:0] mask, input integer limit, output ok);
    begin
        ok = 0;
        for (t = 0; t < limit && !ok; t = t + 1) begin
            inb(B + 7, b);
            if (b & mask) ok = 1;
        end
    end
endtask

task make_frame(input [47:0] da, input integer len, input integer seed);
    begin
        for (i = 0; i < 6; i = i + 1) frame[i] = da >> (8 * (5 - i));
        for (i = 0; i < 6; i = i + 1) frame[6 + i] = 8'h10 + i;
        frame[12] = 8'h08; frame[13] = 8'h00;
        for (i = 14; i < len; i = i + 1) frame[i] = (i * 7 + seed) & 8'hFF;
    end
endtask

// send len bytes from frame[] (remote DMA write to 0x4000, transmit)
task send(input integer len);
    reg ok;
    begin
        outb(B + 7, 8'h40);
        outb(B + 10, ((len + 1) & ~1) & 8'hFF); outb(B + 11, ((len + 1) & ~1) >> 8);
        outb(B + 8, 8'h00); outb(B + 9, 8'h40);
        outb(B + 0, 8'h12);
        for (i = 0; i < len; i = i + 2) outw(B + 16, { frame[i + 1], frame[i] });
        wait_isr(8'h40, 100, ok);
        if (!ok) begin $display("FAIL: remote write did not complete"); errors = errors + 1; end
        outb(B + 7, 8'h40);
        outb(B + 4, 8'h40); outb(B + 5, len & 8'hFF); outb(B + 6, len >> 8);
        outb(B + 0, 8'h26);
        wait_isr(8'h02, 2000, ok);
        if (!ok) begin $display("FAIL: no PTX"); errors = errors + 1; end
        outb(B + 7, 8'h02);
    end
endtask

// read one frame from the ring at BNRY+1 .. and check it against frame[] / exp_len, exp_status
reg [7:0] bnry, nextp, rstat, curr;
reg [15:0] rlen;
task receive_check(input integer len, input [7:0] exp_status);
    reg ok;
    integer pad, page, j, first;
    begin
        pad = (len < 60) ? 60 : len;
        wait_isr(8'h01, 3000, ok);
        if (!ok) begin $display("FAIL: no PRX (len %0d)", len); errors = errors + 1; end
        else begin
            outb(B + 7, 8'h01);
            inb(B + 3, bnry);
            page = (bnry + 1 >= 8'h80) ? 8'h46 : bnry + 1;
            outb(B + 10, 4); outb(B + 11, 0); outb(B + 8, 0); outb(B + 9, page);
            outb(B + 0, 8'h0A);
            inw(B + 16, w); rstat = w[7:0]; nextp = w[15:8];
            inw(B + 16, rlen);
            if (rstat !== exp_status || rlen !== pad + 4) begin
                $display("FAIL: header status %h (want %h) len %0d (want %0d) next %h", rstat, exp_status, rlen, pad + 4, nextp);
                errors = errors + 1;
            end
            // data: page*256+4 .., in two parts if it runs past the ring end (as 8390.c does)
            first = 16'h8000 - (page * 256 + 4);
            if (first > len) first = len;
            outb(B + 10, first & 8'hFF); outb(B + 11, first >> 8);
            outb(B + 8, 4); outb(B + 9, page);
            outb(B + 0, 8'h0A);
            for (j = 0; j < len; j = j + 2) begin
                if (j == first) begin            // second part from PSTART (first is even here)
                    outb(B + 10, (len - first) & 8'hFF); outb(B + 11, (len - first) >> 8);
                    outb(B + 8, 0); outb(B + 9, 8'h46);
                    outb(B + 0, 8'h0A);
                end
                inw(B + 16, w);
                if (w[7:0] !== frame[j] || (j + 1 < len && w[15:8] !== frame[j + 1])) begin
                    if (errors < 10) $display("FAIL: data byte %0d: %h%h want %h%h", j, w[15:8], w[7:0], frame[j + 1], frame[j]);
                    errors = errors + 1;
                end
            end
            outb(B + 3, (nextp == 8'h46) ? 8'h7F : nextp - 1);       // BNRY = next - 1
        end
    end
endtask

reg ok;
initial begin
    #200 rst_n = 1;
    #200;
    // ---- reset port, wait for ISR.RST
    inb(B + 31, b); outb(B + 31, b);
    wait_isr(8'h80, 50, ok);
    if (!ok) begin $display("FAIL: no reset"); errors = errors + 1; end
    // ---- PROM (byte mode, as the probes do)
    outb(B + 0, 8'h21); outb(B + 14, 8'h48); outb(B + 10, 0); outb(B + 11, 0);
    outb(B + 15, 0); outb(B + 7, 8'hFF); outb(B + 12, 8'h20); outb(B + 13, 8'h02);
    outb(B + 10, 32); outb(B + 11, 0); outb(B + 8, 0); outb(B + 9, 0); outb(B + 0, 8'h0A);
    for (k = 0; k < 32; k = k + 1) begin
        inb(B + 16, b);
        if (k < 12 && b !== (MAC >> (8 * (5 - k / 2)) & 8'hFF)) begin $display("FAIL: PROM %0d = %h", k, b); errors = errors + 1; end
        if (k >= 28 && b !== 8'h57) begin $display("FAIL: PROM signature %0d = %h", k, b); errors = errors + 1; end
    end
    // ---- init (word mode)
    outb(B + 0, 8'h21); outb(B + 14, 8'h49); outb(B + 10, 0); outb(B + 11, 0);
    outb(B + 12, 8'h04); outb(B + 13, 8'h00); outb(B + 4, 8'h40);
    outb(B + 1, 8'h46); outb(B + 3, 8'h46); outb(B + 2, 8'h80);
    outb(B + 7, 8'hFF); outb(B + 15, 8'h1F);
    outb(B + 0, 8'h61);
    for (k = 0; k < 6; k = k + 1) outb(B + 1 + k, MAC >> (8 * (5 - k)));
    outb(B + 7, 8'h47);
    for (k = 0; k < 8; k = k + 1) outb(B + 8 + k, 8'hFF);
    outb(B + 0, 8'h22);

    // ---- unicast to us
    make_frame(MAC, 114, 1); send(114); receive_check(114, 8'h01);
    // ---- broadcast, short (padded to 60)
    make_frame(48'hFFFFFFFFFFFF, 42, 2); send(42); receive_check(42, 8'h21);
    // ---- unicast to someone else: dropped
    make_frame(48'h02_00_00_00_00_99, 100, 3); send(100);
    wait_isr(8'h01, 400, ok);
    if (ok) begin $display("FAIL: frame for another station was received"); errors = errors + 1; outb(B + 7, 8'h01); end
    // ---- promiscuous: accepted
    outb(B + 12, 8'h14);
    make_frame(48'h02_00_00_00_00_99, 100, 4); send(100); receive_check(100, 8'h01);
    outb(B + 12, 8'h04);
    // ---- many frames: the ring wraps (pages 0x46-0x7F)
    for (n = 0; n < 40; n = n + 1) begin
        make_frame(MAC, 200 + n * 7, 10 + n); send(200 + n * 7); receive_check(200 + n * 7, 8'h01);
    end
    outb(B + 0, 8'h62); inb(B + 7, curr); outb(B + 0, 8'h22);
    $display("CURR %h after the ring test", curr);
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d errors)", errors);
    $finish;
end
initial begin #100000000; $display("RESULT: FAIL (timeout)"); $finish; end
endmodule
