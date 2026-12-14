// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// D3 (docs/DIRECTDRAW.md section 7) on asvga + svga_scanout, connected as in pc_soc, 640x480 8 bpp (+define+M1024:
// 1024x768, the 65 MHz pixel clock - where the DMA side takes the start soonest after the window's end):
//  - status: a new sample every line (st_tog), the line number one more each time (0 = the first visible line, on
//    through blanking, back to 0 after line 524), in vertical blank exactly for lines 480-524
//  - the one-write display start (ds_we): flip pending at once; it clears only when the new start is in effect - the
//    first DMA request of every frame that starts after the clear is the new start's line - and within 2 frames
//  - a VBE X_OFFSET / Y_OFFSET write takes the display start back from the one-write register
// Run: sim/svga_dd/run.sh
`timescale 1ns/1ps
module tb_svga_dd;
reg clk = 0, clk_px = 0, ui_clk = 0;
always #5.5 clk = ~clk;                 // ~90 MHz
`ifdef M1024
localparam XRES = 1024, YRES = 768, VTOT = 806, VSE = 777, HTOT = 1344;
always #7.69 clk_px = ~clk_px;          // 65 MHz
`else
localparam XRES = 640, YRES = 480, VTOT = 525, VSE = 492, HTOT = 800;
always #19.9 clk_px = ~clk_px;          // 25.1 MHz
`endif
always #6 ui_clk = ~ui_clk;             // 83 MHz
reg rst_n = 0, rst_px_n = 0, ui_rst = 1;
// asvga's I/O port (as the CPU drives it: index then data, word writes)
reg [15:0] io_address = 0; reg [3:0] io_byteenable = 0; reg io_write = 0; reg [31:0] io_writedata = 0;
wire [31:0] io_readdata; wire sel;
reg ds_we = 0; reg [23:0] ds_val = 0;
wire enabled, dac8; wire [15:0] xres, yres, vw; wire [7:0] bpp, offw; wire [23:0] start; wire [17:0] stride;
wire [79:0] pos; wire win_en; wire [7:0] win_bank;
asvga regs (.clk(clk), .rst_n(rst_n), .io_address(io_address), .io_byteenable(io_byteenable), .io_read(1'b0),
    .io_write(io_write), .io_writedata(io_writedata), .io_readdata(io_readdata), .sel(sel), .enabled(enabled),
    .dac8(dac8), .xres(xres), .yres(yres), .bpp(bpp), .virt_width(vw), .start_offset(start), .stride(stride),
    .offw_cnt(offw), .pos(pos), .win_en(win_en), .win_bank(win_bank), .ds_we(ds_we), .ds_val(ds_val));
wire hs, vs, blank_n, active, vr, sc_req; wire [23:0] sc_line; wire [7:0] r, g, b; wire [1:0] clk_sel;
wire [7:0] d0, d1, d2, d3;
wire flip_pend, st_vb, st_tog;
reg dv = 0;                             // DDR3 stand-in: every request answered the next ui_clk
always @(posedge ui_clk) dv <= sc_req; wire [11:0] st_line;
svga_scanout dut (.clk(clk), .mode_enabled(enabled), .mode_xres(xres), .mode_yres(yres), .mode_bpp(bpp),
    .mode_dac8(dac8), .mode_start(start), .mode_stride(stride), .clk_sel(clk_sel), .pos(pos[79:32]),
    .cur_en(1'b0), .cur_x(12'sd0), .cur_y(12'sd0), .cur_we(1'b0), .cur_wa(7'd0), .cur_wd(32'd0), .cur_col(96'd0),
    .ds_we(ds_we), .flip_pend(flip_pend), .st_line(st_line), .st_vb(st_vb), .st_tog(st_tog),
    .pal_we(1'b0), .pal_index(8'd0), .pal_rgb(24'd0),
    .ui_clk(ui_clk), .ui_rst(ui_rst), .sc_req(sc_req), .sc_line(sc_line), .sc_ack(sc_req), .sc_data_valid(dv),
    .sc_data(128'd0), .clk_px(clk_px), .rst_px_n(rst_px_n), .active(active), .hs(hs), .vs(vs), .blank_n(blank_n),
    .vretrace(vr), .r(r), .g(g), .b(b), .dbg_uf_gray(d0), .dbg_ovf_gray(d1), .dbg_inflight(d2), .dbg_mode_drops(d3));

integer errors = 0;
task fail(input string s); begin errors++; if (errors < 20) $display("FAIL %s (t=%0t)", s, $time); end endtask

// ---- asvga writes: index (word to 1CEh = dword 1CCh bytes 2-3), data (word to 1CFh: byte 3 of 1CCh, byte 0 of 1D0h)
task io(input [15:0] a, input [3:0] be, input [31:0] d);
    begin @(negedge clk); io_address = a; io_byteenable = be; io_writedata = d; io_write = 1; @(negedge clk); io_write = 0; end
endtask
task vbe(input [15:0] idx, input [15:0] v);
    begin io(16'h01CC, 4'b1100, { idx, 16'd0 }); io(16'h01CC, 4'b1000, { v[7:0], 24'd0 }); io(16'h01D0, 4'b0001, { 24'd0, v[15:8] }); end
endtask
task ds(input [23:0] v); begin @(negedge clk); ds_val = v; ds_we = 1; @(negedge clk); ds_we = 0; end endtask

// ---- the DMA side: the first request after each frame's FIFO reset = the frame's start line
reg        u_rst_q = 1;
reg [23:0] frame_line = 0; integer frames = 0;
always @(posedge ui_clk) begin
    u_rst_q <= dut.u_fifo_rst;
    if (!dut.u_fifo_rst && u_rst_q) frames <= frames + 1;          // a frame's requests begin
    if (sc_req && dut.col == 0 && dut.row == 0 && !dut.u_fifo_rst) frame_line <= sc_line;
end
function automatic [23:0] want_line(input [23:0] off); want_line = 24'h800000 + { 4'd0, off[23:4] }; endfunction

// ---- status: every sample checked against the previous one
reg [2:0] tg; reg [11:0] prev = 12'hFFF; integer samples = 0;
always @(posedge clk) begin
    tg <= { tg[1:0], st_tog };
    if (active && tg[2] != tg[1]) begin
        samples = samples + 1;
        if (prev != 12'hFFF && st_line != ((prev == VTOT - 1) ? 12'd0 : prev + 12'd1)) fail($sformatf("status line %0d after %0d", st_line, prev));
        if (st_vb != (st_line >= YRES)) fail($sformatf("status vblank %0d at line %0d", st_vb, st_line));
        prev = st_line;
    end
end

// ---- flips: after each clear, the next 2 frame starts must use the new line
// the FIFO-reset window: lines VSE..VSE+7 (the DMA side takes the start at its end)
task wait_px(input integer v, input integer h);
    begin @(posedge clk_px); while (!(dut.vc == v && dut.hc == h)) @(posedge clk_px); end
endtask
task flip_check(input [23:0] off, input integer delay_px);
    integer f0, t; reg in_win;
    begin
        repeat (delay_px) @(posedge clk_px);
        ds(off);
        @(posedge clk); @(posedge clk);
        if (!flip_pend) fail("flip pending not set by the write");
        // promptness: clear by the end of the first window that starts after the write (+ a few clocks to cross)
        in_win = dut.vc >= VSE && dut.vc < VSE + 8;
        if (in_win) wait_px(VSE + 8, 0);
        wait_px(VSE, 0); wait_px(VSE + 8, 0);
        repeat (20) @(posedge clk);
        if (flip_pend) fail($sformatf("flip pending still set after the window that took the start (written in it: %0d)", in_win));
        t = 0; while (flip_pend && t < 2 * 1700000) begin @(posedge clk); t++; end
        if (flip_pend) fail("flip pending still set after 2 frames");
        // cleared = the frame just begun shows the new start (its first request follows the FIFO reset at once)
        repeat (40) @(posedge ui_clk);
        if (frame_line != want_line(off)) fail($sformatf("frame running when flip pending cleared starts at %h, want %h", frame_line, want_line(off)));
        f0 = frames;
        while (frames < f0 + 2) @(posedge ui_clk);
        repeat (20) @(posedge ui_clk);
        if (frame_line != want_line(off)) fail($sformatf("frame after flip pending cleared starts at %h, want %h", frame_line, want_line(off)));
    end
endtask

initial begin : main
    integer i;
    repeat (5) @(posedge clk); rst_n = 1; rst_px_n = 1; ui_rst = 0;
    vbe(1, XRES); vbe(2, YRES); vbe(3, 8); vbe(6, XRES); vbe(4, 16'h0041);  // 8 bpp, LFB
    while (frames < 2) @(posedge ui_clk);
    repeat (30) @(posedge ui_clk);
    if (frame_line != 24'h800000) fail($sformatf("start line %h before any flip", frame_line));
    // flips at many points of the frame (in the picture, in blanking, around the FIFO-reset window)
    for (i = 0; i < 12; i++) flip_check((i % 2) ? 24'h04B000 : 24'h0C0000 + i * 24'h1000, 1000 + i * 34567 * HTOT / 800);
    // a flip right before the window, one inside it
    flip_check(24'h0A0000, 0);
    // flips written just before the window's end (where the DMA side takes the start), 0-120 pixel clocks early
    for (i = 0; i < 25; i++) begin
        wait_px(VSE + 7, HTOT - 1 - 5 * i);
        flip_check((i % 2) ? 24'h04B000 : 24'h12C000, 0);
    end
    // ... and across the window's end itself, in 3 ns steps over 240 ns (the end's pixel edge is ~2 pixel clocks after
    // hc 798; the clk side sees it ~3 clocks later, the DMA side takes the start ~2 pixel clocks later)
    for (i = 0; i < 80; i++) begin
        wait_px(VSE + 7, HTOT - 2);
        #(i * 3);
        flip_check((i % 2) ? 24'h04B000 : 24'h12C000, 0);
    end
    // the VBE offsets take the start back (Y_OFFSET 2 rows)
    vbe(9, 2);
    begin integer f0; f0 = frames; while (frames < f0 + 2) @(posedge ui_clk); repeat (20) @(posedge ui_clk); end
    if (frame_line != want_line(2 * XRES)) fail($sformatf("VBE Y_OFFSET after a one-write start: %h", frame_line));
    if (samples < 2 * VTOT) fail("too few status samples");
    $display("%0d status samples, %0d frames", samples, frames);
    if (errors == 0) $display("PASS"); else $display("FAIL (%0d)", errors);
    $finish;
end
initial begin #20_000_000_000; $display("FAIL: timeout"); $finish; end
endmodule
