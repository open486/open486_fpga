// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// svga_scanout's picture position (DISPI 22h-24h): in 800x600 the horizontal / vertical sync must start H pixels /
// V lines earlier than the standard (picture right / down), with the line and frame lengths unchanged.
// Measured against blank_n: pixels from the end of the active line to the sync, lines from the end of the frame.
// Run: sim/svga_pos/run.sh
`timescale 1ns/1ps
module tb_svga_pos;
reg clk = 0, clk_px = 0, ui_clk = 0;
always #10 clk = ~clk;
always #12.5 clk_px = ~clk_px;
always #6 ui_clk = ~ui_clk;
reg rst_px_n = 0, ui_rst = 1;
reg [47:0] pos = 0;
wire hs, vs, blank_n, active, sc_req; wire [23:0] sc_line; wire [7:0] r, g, b; wire [1:0] clk_sel;
wire [7:0] d0, d1, d2, d3;
svga_scanout dut (.clk(clk), .mode_enabled(1'b1), .mode_xres(16'd800), .mode_yres(16'd600), .mode_bpp(8'd8),
    .mode_dac8(1'b0), .mode_start(24'd0), .mode_stride(18'd800), .clk_sel(clk_sel), .pos(pos),
    .cur_en(1'b0), .cur_x(12'sd0), .cur_y(12'sd0), .cur_we(1'b0), .cur_wa(7'd0), .cur_wd(32'd0), .cur_col(96'd0),
    .pal_we(1'b0), .pal_index(8'd0), .pal_rgb(24'd0),
    .ui_clk(ui_clk), .ui_rst(ui_rst), .sc_req(sc_req), .sc_line(sc_line), .sc_ack(1'b0), .sc_data_valid(1'b0),
    .sc_data(128'd0), .clk_px(clk_px), .rst_px_n(rst_px_n), .active(active), .hs(hs), .vs(vs), .blank_n(blank_n),
    .r(r), .g(g), .b(b), .dbg_uf_gray(d0), .dbg_ovf_gray(d1), .dbg_inflight(d2), .dbg_mode_drops(d3));

integer errors = 0;
// one frame: pixels from the last active pixel to the hsync start; line period; lines from the last active line
// to the vsync start
task automatic measure(output integer h_gap, output integer h_per, output integer v_gap);
    integer n, last_blank_fall, t_hs, lines, t0;
    reg bq, hq, vq; integer line_end_seen;
    // wait for a frame start (vsync rise, positive polarity in 800x600)
    vq = vs; while (!(vs && !vq)) begin vq = vs; @(posedge clk_px); end
    // hsync relative to the end of an active line in the middle of the frame
    repeat (100) begin hq = hs; @(posedge clk_px); while (!(hs && !hq)) begin hq = hs; @(posedge clk_px); end end
    bq = blank_n; n = 0; while (!(!blank_n && bq)) begin bq = blank_n; @(posedge clk_px); end
    n = 0; while (!hs) begin n++; @(posedge clk_px); end
    h_gap = n;
    t0 = 0; hq = hs; while (hs) @(posedge clk_px); while (!hs) begin t0++; @(posedge clk_px); end
    n = 0; while (hs) begin n++; @(posedge clk_px); end
    h_per = t0 + n;
    // vsync relative to the frame's last active line: count hsyncs from the last blank_n fall of the frame
    lines = 0; vq = vs;
    while (!(vs && !vq)) begin
        vq = vs; hq = hs; @(posedge clk_px);
        if (blank_n) lines = 0;
        else if (hs && !hq) lines++;
    end
    v_gap = lines;
endtask

initial begin : main
    integer hg0, hp0, vg0, hg, hp, vg;
    repeat (5) @(posedge clk_px); rst_px_n = 1; ui_rst = 0;
    repeat (50) @(posedge clk);
    measure(hg0, hp0, vg0);
    $display("standard: sync %0d pixels after the active line, line %0d pixels, vsync %0d lines after the frame", hg0, hp0, vg0);
    if (hp0 != 1056) begin errors++; $display("FAIL line length %0d", hp0); end
    pos[31:16] = { 8'sd1, 8'sd5 };                       // 800x600: H +5 (right), V +1 (down)
    measure(hg, hp, vg); measure(hg, hp, vg);
    $display("H +5 V +1: sync %0d, line %0d, vsync %0d", hg, hp, vg);
    if (hg != hg0 - 5 || hp != hp0 || vg != vg0 - 1) begin errors++; $display("FAIL"); end
    pos[31:16] = { -8'sd3, -8'sd2 };                     // H -2 (left), V -3 (up)
    measure(hg, hp, vg); measure(hg, hp, vg);
    $display("H -2 V -3: sync %0d, line %0d, vsync %0d", hg, hp, vg);
    if (hg != hg0 + 2 || hp != hp0 || vg != vg0 + 3) begin errors++; $display("FAIL"); end
    if (errors == 0) $display("PASS"); else $display("FAIL (%0d)", errors);
    $finish;
end
initial begin #400_000_000; $display("FAIL: timeout"); $finish; end
endmodule
