// sb16.v test: DSP commands and mixer through the ports, playback through a model of
// the ISA DMA channel (one byte per request, acknowledge pulse), output samples checked.
`timescale 1ns/1ps
module tb_sb16;
reg clk = 0, rst_n = 0;
always #10 clk = ~clk;
reg  [15:0] io_address = 0;
reg  [3:0]  io_byteenable = 0;
reg         io_read = 0, io_write = 0;
reg  [31:0] io_writedata = 0;
wire        sel, rdv, irq, dma_req, dma16_req, al, ar;
reg         dma16_ack = 0;
reg  [15:0] dma16_data = 0;
wire [31:0] rdata;
reg         dma_ack = 0;
reg  [7:0]  dma_data = 0;
wire [7:0]  dma_wdata;
reg  [15:0] cdl = 0, cdr = 0;                     // CD audio in (-DCD_AUDIO: mixed with 36h / 37h, 3Ch bits 2 / 1)

sb16 #(.BASE(16'h0220), .CLK_HZ(50_000_000)) dut (.clk(clk), .rst_n(rst_n),
    .io_address(io_address), .io_byteenable(io_byteenable), .io_read(io_read), .io_write(io_write),
    .io_writedata(io_writedata), .sel(sel), .io_readdatavalid(rdv), .io_readdata(rdata), .irq(irq),
    .dma_req(dma_req), .dma_ack(dma_ack), .dma_readdata(dma_data), .dma_writedata(dma_wdata),
    .dma16_req(dma16_req), .dma16_ack(dma16_ack), .dma16_readdata(dma16_data), .dma16_writedata(),
    .audio_l(al), .audio_r(ar), .test_tone(1'b0), .led_active(), .led_signal(), .cd_l(cdl), .cd_r(cdr));

// DMA model: memory bytes mem[addr], addr counts up
reg [7:0] mem [0:65535];
integer addr = 0, dstate = 0, dwait = 0;
always @(posedge clk) begin
    dma_ack <= 0; dma16_ack <= 0;
    case (dstate)
    0: if (dma_req) begin dstate <= 1; dwait <= 3; end
       else if (dma16_req) begin dstate <= 4; dwait <= 3; end
    1: if (dwait == 0) begin dma_ack <= 1; dma_data <= mem[addr]; addr <= addr + 1; dstate <= 2; end else dwait <= dwait - 1;
    4: if (dwait == 0) begin dma16_ack <= 1; dma16_data <= { mem[addr + 1], mem[addr] }; addr <= addr + 2; dstate <= 2; end else dwait <= dwait - 1;
    2: dstate <= 3;
    3: if (!dma_req) dstate <= 0; else dstate <= 0;
    endcase
end

integer errors = 0, i;
integer fm_pl, fm_pr, fm_t;
task fm_w(input [15:0] port, input [7:0] r, input [7:0] v);   // index port, then data port
    begin outb(port, r); outb(port + 16'd1, v); end
endtask
task fm_peak(input integer cycles);                            // peak of the FM output
    begin
        fm_pl = 0; fm_pr = 0;
        for (fm_t = 0; fm_t < cycles; fm_t = fm_t + 1) begin
            @(negedge clk);
            if ($signed(dut.fm_l) > fm_pl) fm_pl = $signed(dut.fm_l);
            if ($signed(dut.fm_r) > fm_pr) fm_pr = $signed(dut.fm_r);
        end
    end
endtask
task outb(input [15:0] p, input [7:0] v);
    begin @(negedge clk); io_address = p & 16'hFFFC; io_byteenable = 4'b0001 << p[1:0];
          io_writedata = { 24'd0, v } << (8 * p[1:0]); io_write = 1; @(negedge clk); io_write = 0; end
endtask
task inb(input [15:0] p, output [7:0] v);
    begin @(negedge clk); io_address = p & 16'hFFFC; io_byteenable = 4'b0001 << p[1:0]; io_read = 1;
          @(negedge clk); io_read = 0; while (!rdv) @(negedge clk); v = rdata >> (8 * p[1:0]); end
endtask
reg [7:0] b;
task dsp_read(output [7:0] v);
    integer t;
    begin
        b = 0;
        for (t = 0; t < 100 && !b[7]; t = t + 1) inb(16'h22E, b);
        if (!b[7]) begin $display("FAIL: DSP has no data"); errors = errors + 1; end
        inb(16'h22A, v);
    end
endtask
task chk(input [7:0] got, input [7:0] want, input [8*24-1:0] what);
    if (got !== want) begin $display("FAIL: %0s = %h, want %h", what, got, want); errors = errors + 1; end
endtask

// output sample capture: at each tick of the DUT, record the sample it will play
integer nout = 0;
reg signed [15:0] cap_l [0:255], cap_r [0:255];
reg rec = 0;
reg signed [15:0] last_l = 0, last_r = 0;
always @(posedge clk) begin
    if ((dut.out_l !== last_l || dut.out_r !== last_r) && nout < 256 && rec) begin
        cap_l[nout] <= dut.out_l; cap_r[nout] <= dut.out_r; nout <= nout + 1;
    end
    last_l <= dut.out_l; last_r <= dut.out_r;
end

integer t;
initial begin
    for (i = 0; i < 65536; i = i + 1) mem[i] = (i * 37 + (i >> 3)) & 8'hFF;
    #200 rst_n = 1; #100;
    // ---- reset
    outb(16'h226, 1); #500; outb(16'h226, 0);
    dsp_read(b); chk(b, 8'hAA, "reset");
    // ---- version, invert, test register
    outb(16'h22C, 8'hE1); dsp_read(b); chk(b, 8'h04, "version major"); dsp_read(b); chk(b, 8'h05, "version minor");
    outb(16'h22C, 8'hE0); outb(16'h22C, 8'h5A); dsp_read(b); chk(b, 8'hA5, "E0");
    outb(16'h22C, 8'hE4); outb(16'h22C, 8'h3C); outb(16'h22C, 8'hE8); dsp_read(b); chk(b, 8'h3C, "test reg");
    // ---- E3 copyright string
    begin : e3
        reg [8*45-1:0] str;
        integer k;
        str = 0;
        outb(16'h22C, 8'hE3);
        for (k = 0; k < 45; k = k + 1) begin dsp_read(b); str = { str[8*44-1:0], b }; end
        if (str !== { "COPYRIGHT (C) CREATIVE TECHNOLOGY LTD, 1992.", 8'h00 } >> 0 && str[8*45-1:8] !== "COPYRIGHT (C) CREATIVE TECHNOLOGY LTD, 1992")
            begin $display("FAIL: E3 string %s", str); errors = errors + 1; end
        else $display("E3: %s", str);
        inb(16'h22E, b); chk(b & 8'h80, 8'h00, "E3 done");
    end
    outb(16'h224, 8'h82); inb(16'h225, b); chk(b & 8'hF0, 8'h20, "mixer 82 version");
    // ---- ASP commands: argument lengths and replies (the Windows driver's CSP probe)
    outb(16'h22C, 8'h05); outb(16'h22C, 8'h00); outb(16'h22C, 8'h00);     // set codec parameter
    outb(16'h22C, 8'h04); outb(16'h22C, 8'hF1);                           // ASP mode: init
    outb(16'h22C, 8'h0E); outb(16'h22C, 8'h83); outb(16'h22C, 8'h55);     // reg 83 = 55
    outb(16'h22C, 8'h0F); outb(16'h22C, 8'h83); dsp_read(b); chk(b, 8'hAA, "ASP 83 (1)");
    outb(16'h22C, 8'h0F); outb(16'h22C, 8'h83); dsp_read(b); chk(b, 8'h55, "ASP 83 (2)");
    outb(16'h22C, 8'h04); outb(16'h22C, 8'h00);
    outb(16'h22C, 8'h0F); outb(16'h22C, 8'h83); dsp_read(b); chk(b, 8'h55, "ASP 83 (no init)");
    outb(16'h22C, 8'hE1); dsp_read(b); chk(b, 8'h04, "version after ASP"); dsp_read(b);
    // ---- Windows 98 SB16.VXD's genuine-DSP check (its routine BE00, run at the end of the device's start; any
    // other answer fails the start: Device Manager code 10): 0F 09 -> F8; F9 0E -> FF; F9 0F -> 07; F9 0B 23 24 2B
    // 2C 2D -> 00; F9 37 -> 38
    outb(16'h22C, 8'h0F); outb(16'h22C, 8'h09); dsp_read(b); chk(b, 8'hF8, "DSP reg 09 (0F 09)");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h0E); dsp_read(b); chk(b, 8'hFF, "F9 0E");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h0F); dsp_read(b); chk(b, 8'h07, "F9 0F");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h0B); dsp_read(b); chk(b, 8'h00, "F9 0B");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h23); dsp_read(b); chk(b, 8'h00, "F9 23");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h24); dsp_read(b); chk(b, 8'h00, "F9 24");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h2B); dsp_read(b); chk(b, 8'h00, "F9 2B");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h2C); dsp_read(b); chk(b, 8'h00, "F9 2C");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h2D); dsp_read(b); chk(b, 8'h00, "F9 2D");
    outb(16'h22C, 8'hF9); outb(16'h22C, 8'h37); dsp_read(b); chk(b, 8'h38, "F9 37");
    // ---- mixer readback, SB Pro mapping, reset
    outb(16'h224, 8'h32); outb(16'h225, 8'h88); outb(16'h224, 8'h32); inb(16'h225, b); chk(b, 8'h88, "mixer 32 readback");
    outb(16'h224, 8'h22); outb(16'h225, 8'hE6); outb(16'h224, 8'h30); inb(16'h225, b); chk(b, 8'hE8, "SBPro 22 -> 30");
    outb(16'h224, 8'h31); inb(16'h225, b); chk(b, 8'h68, "SBPro 22 -> 31");
    outb(16'h224, 8'h22); inb(16'h225, b); chk(b, 8'hE6, "SBPro 22 readback");
    outb(16'h224, 8'h00); outb(16'h225, 8'h00); outb(16'h224, 8'h30); inb(16'h225, b); chk(b, 8'hC0, "mixer reset 30");
    outb(16'h224, 8'h44); inb(16'h225, b); chk(b, 8'h80, "mixer reset 44");
    // ---- MPU-401: reset ACK, UART mode ACK, reset in UART mode without ACK
    inb(16'h331, b); chk(b & 8'hC0, 8'h80, "MPU status idle");
    outb(16'h331, 8'hFF); inb(16'h331, b); chk(b & 8'hC0, 8'h00, "MPU data after reset"); inb(16'h330, b); chk(b, 8'hFE, "MPU ACK");
    outb(16'h331, 8'h3F); inb(16'h330, b); chk(b, 8'hFE, "MPU UART ACK");
    outb(16'h330, 8'h90); outb(16'h331, 8'hFF); inb(16'h331, b); chk(b & 8'h80, 8'h80, "MPU UART reset: no ACK");
    // ---- 80h silence -> 8-bit IRQ; 38h takes its argument
    outb(16'h22C, 8'h41); outb(16'h22C, 8'hAC); outb(16'h22C, 8'h44);
    outb(16'h22C, 8'h80); outb(16'h22C, 8'd20); outb(16'h22C, 0);
    t = 0; while (!irq && t < 100000) begin @(negedge clk); t = t + 1; end
    if (!irq) begin $display("FAIL: no IRQ after 80h"); errors = errors + 1; end
    inb(16'h22E, b);
    outb(16'h22C, 8'h38); outb(16'h22C, 8'hE1);       // MIDI byte E1 (not a command)
    outb(16'h22C, 8'hE1); dsp_read(b); chk(b, 8'h04, "E1 after 38"); dsp_read(b);
    // ---- mixer
    outb(16'h224, 8'h80); inb(16'h225, b); chk(b, 8'h02, "mixer 80");
    outb(16'h224, 8'h81); inb(16'h225, b); chk(b, 8'h22, "mixer 81");
    // ---- forced IRQ + acknowledge
    outb(16'h22C, 8'hF2); #100;
    if (!irq) begin $display("FAIL: F2 no IRQ"); errors = errors + 1; end
    outb(16'h224, 8'h82); inb(16'h225, b); chk(b & 8'h03, 8'h01, "mixer 82 (8-bit)");
    inb(16'h22E, b); #50;
    if (irq) begin $display("FAIL: IRQ not acknowledged"); errors = errors + 1; end
    // ---- 16-bit stereo signed auto-init, 44100 Hz, 32 frames per block
    addr = 0; nout = 0; rec = 1;
    outb(16'h22C, 8'h41); outb(16'h22C, 8'hAC); outb(16'h22C, 8'h44);
    outb(16'h22C, 8'hB6); outb(16'h22C, 8'h30); outb(16'h22C, 63); outb(16'h22C, 0);
    t = 0; while (!irq && t < 200000) begin @(negedge clk); t = t + 1; end
    if (!irq) begin $display("FAIL: no 16-bit block IRQ"); errors = errors + 1; end
    outb(16'h224, 8'h82); inb(16'h225, b); chk(b & 8'h03, 8'h02, "mixer 82 (16-bit)");
    inb(16'h22F, b); #50;
    if (irq) begin $display("FAIL: 16-bit IRQ not acknowledged"); errors = errors + 1; end
    t = 0; while (!irq && t < 200000) begin @(negedge clk); t = t + 1; end   // auto-init: a second block
    if (!irq) begin $display("FAIL: no second auto-init block"); errors = errors + 1; end
    inb(16'h22F, b);
    outb(16'h22C, 8'hD9); outb(16'h22C, 8'hD5);       // exit auto-init, pause
    rec = 0;
    // check the captured frames against memory (16-bit little endian, L then R)
    for (i = 0; i < 40 && i < nout; i = i + 1)
        if (cap_l[i] !== { mem[4*i+1], mem[4*i] } || cap_r[i] !== { mem[4*i+3], mem[4*i+2] }) begin
            if (errors < 20) $display("FAIL: frame %0d = %h %h, want %h%h %h%h", i, cap_l[i], cap_r[i], mem[4*i+1], mem[4*i], mem[4*i+3], mem[4*i+2]);
            errors = errors + 1;
        end
    $display("16-bit: %0d frames captured", nout);
    // ---- 8-bit mono single-cycle, time constant A6 (90 us), 16 bytes
    outb(16'h226, 1); #200; outb(16'h226, 0); dsp_read(b);
    addr = 1000; nout = 0; rec = 1;
    outb(16'h22C, 8'h40); outb(16'h22C, 8'hA6);
    outb(16'h22C, 8'h14); outb(16'h22C, 15); outb(16'h22C, 0);
    t = 0; while (!irq && t < 200000) begin @(negedge clk); t = t + 1; end
    if (!irq) begin $display("FAIL: no 8-bit IRQ"); errors = errors + 1; end
    inb(16'h22E, b);
    #2000000; rec = 0;
    if (dut.act) begin $display("FAIL: single-cycle transfer did not stop"); errors = errors + 1; end
    for (i = 0; i < nout; i = i + 1)
        if (cap_l[i] !== { mem[1000 + i] ^ 8'h80, 8'h00 }) begin
            if (errors < 20) $display("FAIL: 8-bit sample %0d = %h want %h00", i, cap_l[i], mem[1000 + i] ^ 8'h80);
            errors = errors + 1;
        end
    $display("8-bit: %0d samples captured (addr %0d)", nout, addr);
    // ---- a 16-bit transfer right after an 8-bit one (no DSP reset): the FIFO starts empty
    addr = 3000; outb(16'h22C, 8'h41); outb(16'h22C, 8'hAC); outb(16'h22C, 8'h44);
    outb(16'h22C, 8'h14); outb(16'h22C, 8'd200); outb(16'h22C, 0);      // 8-bit, then cut short
    #20000;
    addr = 4000; nout = 0; rec = 1;
    outb(16'h22C, 8'hB0); outb(16'h22C, 8'h10); outb(16'h22C, 7); outb(16'h22C, 0);   // 8 words signed mono
    t = 0; while (!dut.irq16 && t < 200000) begin @(negedge clk); t = t + 1; end
    #300000; rec = 0;
    inb(16'h22F, b);
    for (i = 0; i < 4 && i < nout; i = i + 1)
        if (cap_l[i] !== { mem[4000 + 2*i + 1], mem[4000 + 2*i] }) begin
            $display("FAIL: 16-bit after 8-bit, sample %0d = %h want %h%h", i, cap_l[i], mem[4000 + 2*i + 1], mem[4000 + 2*i]);
            errors = errors + 1;
        end
    // ---- Windows XP's start (board trace 12 Dec 2026): 16-bit stereo auto-init with the longest block, B6 30 FF FF
    // (65536 frames = 131072 bytes: a 17-bit byte count wrapped to 0 and the card never asked for DMA)
    addr = 6000; outb(16'h22C, 8'h41); outb(16'h22C, 8'h56); outb(16'h22C, 8'h22);
    outb(16'h22C, 8'hB6); outb(16'h22C, 8'h30); outb(16'h22C, 8'hFF); outb(16'h22C, 8'hFF);
    #200000;
    if (addr < 6000 + 16) begin $display("FAIL: B6 30 FF FF moved %0d bytes (the card did not request DMA)", addr - 6000); errors = errors + 1; end
    else $display("B6 30 FF FF: %0d bytes moved", addr - 6000);
    outb(16'h22C, 8'hD5);                                               // pause it
    #20000;
    // ---- FM (opl3.v): a note through 0x388 / 0x389 sounds on both sides; NEW through
    // 0x222 / 0x223 and the output bits through 0x228 / 0x229 make it left-only
    fm_w(16'h388, 8'h20, 8'h01); fm_w(16'h388, 8'h40, 8'h3F); fm_w(16'h388, 8'h23, 8'h21);
    fm_w(16'h388, 8'h43, 8'h00); fm_w(16'h388, 8'h63, 8'hF0); fm_w(16'h388, 8'h83, 8'h0F);
    fm_w(16'h388, 8'hA0, 8'h44); fm_w(16'h388, 8'hB0, 8'h32);
    fm_peak(120000);                             // (440 Hz: 113k clocks per period)
    if (fm_pl < 3000 || fm_pr < 3000) begin $display("FAIL: FM note peak %0d / %0d", fm_pl, fm_pr); errors = errors + 1; end
    fm_w(16'h222, 8'h05, 8'h01);
    if (!dut.fm.newm) begin $display("FAIL: FM NEW (0x105) not set"); errors = errors + 1; end
    fm_w(16'h228, 8'hC0, 8'h10);
    fm_peak(3000);                                 // (the right sample lags one sample)
    fm_peak(120000);
    if (fm_pl < 3000 || fm_pr != 0) begin $display("FAIL: FM left-only peak %0d / %0d", fm_pl, fm_pr); errors = errors + 1; end
    else $display("FM: note peak ok, NEW + left-only ok");
    fm_w(16'h388, 8'hB0, 8'h12);                  // key off (fast release)
    fm_peak(20000);
    // ---- mixer volumes, every channel different (checked by the mixer check below), then the mixer reset
    begin : mixv
        integer m;
        force dut.out_l = 16'sd23456; force dut.out_r = -16'sd17777;
        for (m = 0; m < 6; m = m + 1) begin outb(16'h224, 8'h30 + m); outb(16'h225, 8'h18 + 8'h28 * m); end
        fm_w(16'h388, 8'hB0, 8'h32);              // FM note on again: the FM side has sound
        repeat (20000) @(posedge clk);
        force dut.out_l = -16'sd32768; force dut.out_r = 16'sd32767;
        repeat (100) @(posedge clk);
        release dut.out_l; release dut.out_r;
        fm_w(16'h388, 8'hB0, 8'h12);
        outb(16'h224, 8'h00); outb(16'h225, 8'h00);
        repeat (20000) @(posedge clk);
    end
`ifdef CD_AUDIO
    // ---- CD audio: 36h / 37h reset to C0h; the CD in the mix (the mixer check below) at volumes, switched off by
    //      3Ch bit 2 / 1 (left / right), SB Pro 28h
    begin : cdmix
        outb(16'h224, 8'h36); inb(16'h225, b); chk(b, 8'hC0, "mixer reset 36 (CD L)");
        outb(16'h224, 8'h37); inb(16'h225, b); chk(b, 8'hC0, "mixer reset 37 (CD R)");
        force dut.out_l = 16'sd0; force dut.out_r = 16'sd0;
        cdl = 16'd20000; cdr = -16'sd25000;
        repeat (20) @(posedge clk);
        if (dut.ccl == 0 || dut.ccr == 0) begin $display("FAIL: CD not in the mix at reset"); errors = errors + 1; end
        outb(16'h224, 8'h36); outb(16'h225, 8'hF8); outb(16'h224, 8'h37); outb(16'h225, 8'h40);
        repeat (20) @(posedge clk);
        outb(16'h224, 8'h3C); outb(16'h225, 8'h1B);       // CD left off
        repeat (20) @(posedge clk);
        if (dut.ccl != 0 || dut.ccr == 0) begin $display("FAIL: 3Ch bit 2 (CD left) off"); errors = errors + 1; end
        outb(16'h224, 8'h3C); outb(16'h225, 8'h19);       // CD right off too
        repeat (20) @(posedge clk);
        if (dut.ccr != 0) begin $display("FAIL: 3Ch bit 1 (CD right) off"); errors = errors + 1; end
        outb(16'h224, 8'h3C); outb(16'h225, 8'h1F);
        outb(16'h224, 8'h28); outb(16'h225, 8'h9F);       // SB Pro CD: 36h = 98h, 37h = F8h
        cdl = -16'sd32768; cdr = 16'sd32767;
        repeat (20) @(posedge clk);
        outb(16'h224, 8'h36); inb(16'h225, b); chk(b, 8'h98, "SBPro 28 -> 36");
        cdl = 0; cdr = 0; release dut.out_l; release dut.out_r;
        outb(16'h224, 8'h00); outb(16'h225, 8'h00);
        repeat (20) @(posedge clk);
    end
`endif
    // ---- sigma-delta: constant input -> duty cycle 0.5 + v/65536 (v after volume 24/32)
    begin : sd
        integer v, ones, k, n;
        integer vals [0:4];
        vals[0] = -30000; vals[1] = -8000; vals[2] = 0; vals[3] = 12000; vals[4] = 30000;
        for (v = 0; v < 5; v = v + 1) begin
            force dut.out_l = vals[v];
            repeat (2000) @(posedge clk);
            ones = 0;
            for (k = 0; k < 40000; k = k + 1) begin @(posedge clk); ones = ones + al; end
            n = vals[v] * 24 * 24 / 1024;
            $display("sigma-delta: in %0d -> duty %0d/1000 (ideal %0d)", vals[v], ones / 40, 500 + n * 1000 / 65536);
            if (ones / 40 - (500 + n * 1000 / 65536) > 3 || (500 + n * 1000 / 65536) - ones / 40 > 3) errors = errors + 1;
        end
        release dut.out_l;
    end
    $display("mixer checks %0d (%0d with sound)", mix_checks, mix_nz);
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d errors)", errors);
    $finish;
end

// mixer check: the volume stage (pipelined for 85 MHz) must give, once its inputs have held for 3 clocks,
// what the one-clock formula gives: div1024(sample * master * voice), for the DSP and the FM sides
function signed [27:0] ref1024(input signed [15:0] x, input [4:0] a, input [4:0] b);
    reg signed [27:0] p;
    begin p = x * $signed({ 1'b0, a }) * $signed({ 1'b0, b }); ref1024 = (p + (p[27] ? 28'sd1023 : 28'sd0)) >>> 10; end
endfunction
reg [93:0] mixin [0:3];
integer mix_checks = 0, mix_nz = 0;
wire [93:0] mixnow = { dut.out_l, dut.out_r, dut.fm_l, dut.fm_r, dut.mx[0][7:3], dut.mx[1][7:3], dut.mx[2][7:3], dut.mx[3][7:3],
                       dut.mx[4][7:3], dut.mx[5][7:3] }
`ifdef CD_AUDIO
                     ^ { cdl, cdr, dut.mx[6][7:3], dut.mx[7][7:3], dut.mx[12][2:1], 50'd0 }   // (any CD input change too)
`endif
                     ;
always @(posedge clk) if (rst_n) begin
    mixin[3] <= mixin[2]; mixin[2] <= mixin[1]; mixin[1] <= mixin[0]; mixin[0] <= mixnow;
    if (mixin[0] == mixnow && mixin[1] == mixnow && mixin[2] == mixnow && mixin[3] == mixnow) begin
        mix_checks = mix_checks + 1;
        if (dut.vl != 0) mix_nz = mix_nz + 1;
        if (dut.vl != ref1024(dut.out_l, dut.mx[0][7:3], dut.mx[2][7:3]) || dut.vr != ref1024(dut.out_r, dut.mx[1][7:3], dut.mx[3][7:3])
            || dut.fl != ref1024(dut.fm_l, dut.mx[0][7:3], dut.mx[4][7:3]) || dut.fr != ref1024(dut.fm_r, dut.mx[1][7:3], dut.mx[5][7:3])
`ifdef CD_AUDIO
            || dut.ccl != (dut.mx[12][2] ? ref1024(cdl, dut.mx[0][7:3], dut.mx[6][7:3]) : 28'sd0)
            || dut.ccr != (dut.mx[12][1] ? ref1024(cdr, dut.mx[1][7:3], dut.mx[7][7:3]) : 28'sd0)
            || dut.ml != dut.vl[17:0] + dut.fl[17:0] + dut.ccl[17:0]
`endif
            ) begin
            if (errors < 10) $display("MIX MISMATCH t=%0t out_l %0d vl %0d want %0d", $time, dut.out_l, dut.vl,
                ref1024(dut.out_l, dut.mx[0][7:3], dut.mx[2][7:3]));
            errors = errors + 1;
        end
    end
end
endmodule
