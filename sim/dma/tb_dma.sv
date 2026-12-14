// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// dma8237 (hw/rtl/port/dma8237.v): channel 1 (8-bit) and channel 5 (16-bit) as the Sound Blaster drives them -
// request, wait for the acknowledge, drop the request - against byte / word memory models with random wait states.
// Checked for random programs: every transfer's address and data (read: memory -> device; write: device -> memory),
// increment / decrement, auto-initialize, the terminal count (status bit, cleared by reading; the channel masks
// itself unless auto-init), the current address / count read back, the page registers, master clear.
// Run: sim/dma/run.sh [+seed=N]
`timescale 1ns/1ps
module tb_dma;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg  [4:0] a = 0; reg s_sel = 0, m_sel = 0, p_sel = 0, wr = 0, rd = 0; reg [7:0] wd = 0;
wire [7:0] rdata;
wire [31:0] b_address, w_address; wire b_read, b_write, w_read, w_write; wire [7:0] b_writedata; wire [15:0] w_writedata;
reg  b_waitrequest = 0, w_waitrequest = 0, b_rv = 0, w_rv = 0; reg [7:0] b_rd = 0; reg [15:0] w_rd = 0;
reg  dreq1 = 0, dreq5 = 0; wire dack1, dack5; wire [7:0] dd8; wire [15:0] dd16;
reg  [7:0] dev8 = 0; reg [15:0] dev16 = 0;

dma8237 dut (.clk(clk), .rst_n(rst_n), .a(a), .s_sel(s_sel), .m_sel(m_sel), .p_sel(p_sel), .wr(wr), .rd(rd),
    .wdata(wd), .rdata(rdata),
    .b_address(b_address), .b_read(b_read), .b_write(b_write), .b_writedata(b_writedata), .b_waitrequest(b_waitrequest),
    .b_readdatavalid(b_rv), .b_readdata(b_rd),
    .w_address(w_address), .w_read(w_read), .w_write(w_write), .w_writedata(w_writedata), .w_waitrequest(w_waitrequest),
    .w_readdatavalid(w_rv), .w_readdata(w_rd),
    .dreq1(dreq1), .dack1(dack1), .dack_data8(dd8), .dev_data8(dev8), .dreq5(dreq5), .dack5(dack5), .dack_data16(dd16),
    .dev_data16(dev16));

integer errors = 0, seed = 1, n_xfer = 0;
initial if (!$value$plusargs("seed=%d", seed)) seed = 1;
`define ERR(msg) begin errors++; if (errors < 20) $display msg; end

// memory: bytes; reads return a function of the address (or what was written)
bit [7:0] mem [bit [23:0]];
function automatic [7:0] mrd(input [23:0] ad); mrd = mem.exists(ad) ? mem[ad] : ad[7:0] ^ ad[15:8] ^ 8'h3C; endfunction
always @(negedge clk) begin b_waitrequest = $urandom % 3 == 0; w_waitrequest = $urandom % 3 == 0; end
reg [23:0] b_pa, w_pa; integer b_pend = 0, w_pend = 0;
always @(posedge clk) begin
    b_rv <= 0; w_rv <= 0;
    if (b_read && !b_waitrequest) begin b_pa <= b_address[23:0]; b_pend <= 1 + $urandom % 4; end
    else if (b_pend > 1) b_pend <= b_pend - 1;
    else if (b_pend == 1) begin b_rv <= 1; b_rd <= mrd(b_pa); b_pend <= 0; end
    if (b_write && !b_waitrequest) mem[b_address[23:0]] = b_writedata;
    if (w_read && !w_waitrequest) begin w_pa <= w_address[23:0]; w_pend <= 1 + $urandom % 4; end
    else if (w_pend > 1) w_pend <= w_pend - 1;
    else if (w_pend == 1) begin w_rv <= 1; w_rd <= { mrd(w_pa + 1), mrd(w_pa) }; w_pend <= 0; end
    if (w_write && !w_waitrequest) begin mem[w_address[23:0]] = w_writedata[7:0]; mem[w_address[23:0] + 1] = w_writedata[15:8]; end
end

// ports: k = 0 slave, 1 master, 2 page; r = register number (slave numbering) / page index
task automatic outp(input int k, input [3:0] r, input [7:0] d);
    @(negedge clk); s_sel = k == 0; m_sel = k == 1; p_sel = k == 2; a = (k == 1) ? { r, 1'b0 } : { 1'b0, r }; wd = d; wr = 1;
    @(negedge clk); wr = 0; s_sel = 0; m_sel = 0; p_sel = 0;
endtask
task automatic inp(input int k, input [3:0] r, output [7:0] d);
    @(negedge clk); s_sel = k == 0; m_sel = k == 1; p_sel = k == 2; a = (k == 1) ? { r, 1'b0 } : { 1'b0, r }; rd = 1;
    @(negedge clk); rd = 0; s_sel = 0; m_sel = 0; p_sel = 0; d = rdata;
endtask

// one program: channel 1 (k = 0) or 5 (k = 1): page, address, count, mode; then n transfers by the device
task automatic run_prog(input int k);
    bit [7:0] page, md, st, v; bit [15:0] addr, cnt, ca, cc; bit dec, ai, rdm; int n, i, units; bit [23:0] pa; bit [15:0] dv, exp;
    page = $urandom; addr = $urandom; cnt = $urandom % 40; dec = $urandom % 4 == 0; ai = $urandom % 3 == 0; rdm = $urandom % 3 != 0;
    md = { 2'b01, dec, ai, rdm ? 2'b10 : 2'b01, 2'b01 };              // single mode, channel 1 of the controller
    outp(k, 4'hA, 8'h05);                                               // mask channel 1
    outp(k, 4'hC, 8'h00);                                               // clear flip-flop
    outp(k, 4'h2, addr[7:0]); outp(k, 4'h2, addr[15:8]);
    outp(k, 4'h3, cnt[7:0]); outp(k, 4'h3, cnt[15:8]);
    outp(2, k ? 4'hB : 4'h3, page);
    outp(k, 4'hB, md);
    inp(k, 4'h8, st);                                                   // clear old terminal counts
    outp(k, 4'hA, 8'h01);                                               // unmask
    units = cnt + 1;
    n = ai ? units + $urandom % 20 : units;
    ca = addr; cc = cnt;
    for (i = 0; i < n; i++) begin
        if (k) dev16 = $urandom; else dev8 = $urandom;
        @(negedge clk); if (k) dreq5 = 1; else dreq1 = 1;
        while (!(k ? dack5 : dack1)) @(negedge clk);
        pa = k ? { page[7:1], ca, 1'b0 } : { page, ca };
        if (rdm) begin
            dv = k ? dd16 : dd8; exp = k ? { mrd(pa + 1), mrd(pa) } : mrd(pa);
            if (dv !== exp) `ERR(("FAIL ch%0d read #%0d at %h: %h, expected %h", k ? 5 : 1, i, pa, dv, exp))
        end
        @(negedge clk); if (k) dreq5 = 0; else dreq1 = 0;
        if (!rdm) begin
            exp = k ? { mrd(pa + 1), mrd(pa) } : mrd(pa); dv = k ? dev16 : dev8;
            if (exp !== dv) `ERR(("FAIL ch%0d write #%0d at %h: memory %h, expected %h", k ? 5 : 1, i, pa, exp, dv))
        end
        n_xfer++;
        if (cc == 0) begin ca = ai ? addr : (dec ? ca - 1 : ca + 1); cc = ai ? cnt : 16'hFFFF; end
        else begin ca = dec ? ca - 1 : ca + 1; cc = cc - 1; end
        repeat ($urandom % 4) @(negedge clk);
    end
    // after the program: the terminal count, the mask, the registers
    repeat (4) @(negedge clk);
    inp(k, 4'h8, st);
    if (!st[1]) `ERR(("FAIL ch%0d: no terminal count in status %b", k ? 5 : 1, st))
    inp(k, 4'h8, st);
    if (st[1]) `ERR(("FAIL ch%0d: terminal count not cleared by the read", k ? 5 : 1))
    inp(k, 4'hF, v);
    if (v[1] !== !ai) `ERR(("FAIL ch%0d: mask %b after the terminal count (auto-init %b)", k ? 5 : 1, v, ai))
    outp(k, 4'hC, 8'h00);
    inp(k, 4'h2, v); exp[7:0] = v; inp(k, 4'h2, v); exp[15:8] = v;
    if (exp[15:0] !== ca) `ERR(("FAIL ch%0d: current address %h, expected %h", k ? 5 : 1, exp[15:0], ca))
    inp(k, 4'h3, v); exp[7:0] = v; inp(k, 4'h3, v); exp[15:8] = v;
    if (exp[15:0] !== cc) `ERR(("FAIL ch%0d: current count %h, expected %h", k ? 5 : 1, exp[15:0], cc))
    // a masked channel does nothing
    if (!ai) begin
        @(negedge clk); if (k) dreq5 = 1; else dreq1 = 1;
        repeat (40) begin @(negedge clk); if (k ? dack5 : dack1) `ERR(("FAIL ch%0d: transfer while masked", k ? 5 : 1)) end
        if (k) dreq5 = 0; else dreq1 = 0;
    end
    outp(k, 4'hA, 8'h05);
endtask

initial begin : main
    int p; bit [7:0] v;
    void'($urandom(seed));
    repeat (3) @(negedge clk); rst_n = 1;
    // page registers: all 16 read back
    for (p = 0; p < 16; p++) outp(2, p, 8'h10 + p * 3);
    for (p = 0; p < 16; p++) begin inp(2, p, v); if (v !== 8'h10 + p * 3) `ERR(("FAIL page %h reads %h", p, v)) end
    // master clear masks everything
    outp(0, 4'hE, 8'h00); outp(0, 4'hD, 8'h00); inp(0, 4'hF, v);
    if (v[3:0] !== 4'hF) `ERR(("FAIL master clear: mask %b", v))
    for (p = 0; p < 60; p++) run_prog(p % 2);
    $display("%0d transfers, %0d errors", n_xfer, errors);
    if (errors == 0) $display("PASS"); else $display("FAIL");
    $finish;
end
initial begin #200_000_000; $display("FAIL: timeout"); $finish; end
endmodule
