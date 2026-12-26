// ddr3_bridge across system (warm) resets: a scanout requester (ui_clk, reset only by ui_rst - like
// svga_scanout / vga_render) keeps reading lines, a system master (clk) writes and reads words, and rst_n pulses
// low at random moments. Every scanout line and every system read must come back with the right data, before and
// after each reset (the old bridge reset its read-owner tags on rst_n and sent later reads to the wrong side).
// Run: iverilog -g2012 -o b.vvp tb_bridge_rst.v ../../hw/rtl/port/ddr3_bridge.v ../../hw/rtl/port/async_fifo.v ../common/mig_app_model.v
//      ../common/mig_app_model.v && vvp -n b.vvp
`timescale 1ns/1ps
module tb;
reg clk = 0, rst_n = 0, ui_rst = 1;
always #10    clk = ~clk;                                   // 50 MHz
`ifdef DDR1CLK
wire ui_clk = clk;
`else
reg ui_clk = 0;
always #6.154 ui_clk = ~ui_clk;                             // 81.25 MHz
`endif

wire [27:0] app_addr; wire [2:0] app_cmd; wire app_en, app_rdy, app_wdf_wren, app_wdf_end, app_wdf_rdy;
wire [127:0] app_wdf_data, app_rd_data; wire [15:0] app_wdf_mask; wire app_rd_data_valid, app_rd_data_end, calib;
reg  [31:0] address = 0, writedata = 0; reg [3:0] byteenable = 4'hF; reg read = 0, write = 0;
wire waitrequest, readdatavalid; wire [31:0] readdata;
reg  sc_req = 0; reg [23:0] sc_line = 0; wire sc_ack, sc_data_valid; wire [127:0] sc_data;

ddr3_bridge dut (
    .clk(clk), .rst_n(rst_n), .wc_en(1'b1),
    .address(address), .byteenable(byteenable), .read(read), .write(write), .writedata(writedata),
    .burstcount(3'd1), .waitrequest(waitrequest), .readdatavalid(readdatavalid), .readdata(readdata),
    .ui_clk(ui_clk), .ui_rst(ui_rst),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid),
    .sc_req(sc_req), .sc_line(sc_line), .sc_ack(sc_ack), .sc_data_valid(sc_data_valid), .sc_data(sc_data));
mig_app_model #(.LINE_BITS(16), .CALIB_CYCLES(50)) mig (
    .ui_clk(ui_clk), .ui_rst(ui_rst), .init_calib_complete(calib),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_end(app_rd_data_end),
    .app_rd_data_valid(app_rd_data_valid));

// display lines 0x8000-0x80FF hold { line, ~line, line, ~line } (written by the testbench, never by the masters)
function [127:0] spat(input [15:0] l); spat = { 16'h0, l, ~16'h0 ^ { 16'h0 }, ~l, 16'h0, l, 16'hFFFF, ~l }; endfunction
integer i;
initial begin #1; for (i = 0; i < 256; i = i + 1) mig.mem[16'h8000 + i] = spat(16'h8000 + i); end

integer errs = 0, sc_n = 0, sys_n = 0, resets = 0, seed = 7;
// ---- the scanout requester: lines in order, data checked in order (a queue of what is outstanding)
reg [15:0] sq [0:1023]; integer sq_w = 0, sq_r = 0, k = 0;
always @(posedge ui_clk) begin
    if (ui_rst) begin sc_req <= 0; end
    else begin
        if (sc_req && sc_ack) begin sc_req <= 0; sq[sq_w % 1024] = sc_line[15:0]; sq_w = sq_w + 1; end
        else if (!sc_req && sq_w - sq_r < 100 && ($random(seed) & 3) == 0) begin
            sc_req <= 1; sc_line <= 24'h8000 + (k % 256); k = k + 1;
        end
        if (sc_data_valid) begin
            if (sq_r >= sq_w) begin if (errs < 10) $display("FAIL %0t: scanout data with no request outstanding", $time); errs = errs + 1; end
            else if (sc_data !== spat(sq[sq_r % 1024])) begin
                if (errs < 10) $display("FAIL %0t: scanout line %h got %h", $time, sq[sq_r % 1024], sc_data); errs = errs + 1;
            end
            sq_r = sq_r + 1; sc_n = sc_n + 1;
        end
    end
end
// ---- the system master: each epoch (between resets) writes its own block of words, reads them back, and reads
// display lines (known data) - a write or read cut short by a reset is simply abandoned
integer ep = 0;
task sys_write(input [31:0] a, input [31:0] d);
    begin @(posedge clk) #1; address = a; writedata = d; write = 1;
          @(posedge clk); while (waitrequest && rst_n) @(posedge clk); #1 write = 0; end
endtask
task sys_read(input [31:0] a, output [31:0] d, output ok);
    begin @(posedge clk) #1; address = a; read = 1; ok = 0;
          @(posedge clk); while (waitrequest && rst_n) @(posedge clk); #1 read = 0;
          while (!readdatavalid && rst_n) @(posedge clk);
          d = readdata; ok = rst_n; end
endtask
reg [31:0] d; reg ok; integer n, base, line;
initial begin
    wait (calib); repeat (20) @(posedge clk); rst_n = 1;
    forever begin
        if (!rst_n) begin @(posedge rst_n); repeat (10) @(posedge clk); ep = ep + 1; end
        base = 32'h00010000 + (ep % 16) * 32'h1000;
        for (n = 0; n < 64 && rst_n; n = n + 1) sys_write(base + n * 4, { ep[15:0], n[15:0] } ^ 32'h5A5A0000);
        for (n = 0; n < 64 && rst_n; n = n + 1) begin
            sys_read(base + n * 4, d, ok);
            if (ok) begin
                sys_n = sys_n + 1;
                if (d !== ({ ep[15:0], n[15:0] } ^ 32'h5A5A0000)) begin
                    if (errs < 10) $display("FAIL %0t: epoch %0d word %0d read %h", $time, ep, n, d); errs = errs + 1;
                end
            end
            line = 16'h8000 + ($random(seed) & 255);                 // a display line: word 0 = { 16'hFFFF, ~line }
            sys_read({ 4'd0, line[15:0], 4'h0 } + 32'd0, d, ok);
            if (ok) begin
                sys_n = sys_n + 1;
                if (d !== { 16'hFFFF, ~line[15:0] }) begin
                    if (errs < 10) $display("FAIL %0t: display line %h word 0 read %h", $time, line[15:0], d); errs = errs + 1;
                end
            end
        end
    end
end
// ---- warm resets at random moments
initial begin
    wait (calib); repeat (20) @(posedge clk);
    repeat (12) begin
        repeat (20000 + ($random(seed) & 32767)) @(posedge clk);   // (the L2 clears its tags for ~8192 clocks after each reset)
        #1 rst_n = 0; resets = resets + 1;
        repeat (20 + ($random(seed) & 255)) @(posedge clk);
        #1 rst_n = 1;
    end
    repeat (5000) @(posedge clk);
    $display("%0s: %0d warm resets, %0d scanout lines, %0d system reads checked, %0d errors",
             errs == 0 ? "PASS" : "FAIL", resets, sc_n, sys_n, errs);
    $finish;
end
initial begin #2 ui_rst = 1; #200 ui_rst = 0; end
initial begin #400_000_000; $display("FAIL: timeout (%0d errors)", errs); $finish; end
endmodule
