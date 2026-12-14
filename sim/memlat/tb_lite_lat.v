// tb_lite_lat (memlat): LiteDRAM's controller latency at the MIG app interface (as ddr3_bridge sees it), ui cycles.
`timescale 1ns/1ps
module tb_lite_lat;
reg clk100 = 1'b0;
always #5 clk100 = ~clk100;
wire ui_clk, ui_rst, calib;
reg  [27:0] app_addr = 0; reg [2:0] app_cmd = 0; reg app_en = 0;
reg  [127:0] app_wdf_data = 0; reg [15:0] app_wdf_mask = 0; reg app_wdf_wren = 0;
wire app_rdy, app_wdf_rdy, app_rd_data_valid; wire [127:0] app_rd_data;
litedram_sim_model mig (.clk100(clk100), .ui_clk(ui_clk), .ui_rst(ui_rst), .init_calib_complete(calib),
    .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy), .app_wdf_data(app_wdf_data),
    .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_wren), .app_wdf_rdy(app_wdf_rdy),
    .app_rd_data(app_rd_data), .app_rd_data_end(), .app_rd_data_valid(app_rd_data_valid));
`define LITE mig
`include "dfi_mon.vh"
integer now = 0;
always @(posedge ui_clk) now <= now + 1;
integer hist [0:2][0:63];
integer i, j, t0, lat, cls, n;
integer refs0;
task rd(input [23:0] line, output integer l, output integer c);
    begin
        @(negedge ui_clk); app_addr = { 1'b0, line, 3'b000 }; app_cmd = 3'b001; app_en = 1'b1;
        @(posedge ui_clk); while (!app_rdy) @(posedge ui_clk);
        c = dm_class(line); t0 = now;
        @(negedge ui_clk); app_en = 1'b0;
        @(posedge ui_clk); while (!app_rd_data_valid) @(posedge ui_clk);
        l = now - t0;
    end
endtask
task wr(input [23:0] line);
    begin
        @(negedge ui_clk); app_addr = { 1'b0, line, 3'b000 }; app_cmd = 3'b000; app_en = 1'b1; app_wdf_wren = 1'b1;
        app_wdf_data = { 4{ line, 8'h5A } }; app_wdf_mask = 16'h0000;
        fork
            begin @(posedge ui_clk); while (!app_rdy) @(posedge ui_clk); @(negedge ui_clk); app_en = 1'b0; end
            begin @(posedge ui_clk); while (!app_wdf_rdy) @(posedge ui_clk); @(negedge ui_clk); app_wdf_wren = 1'b0; end
        join
    end
endtask
reg [31:0] rnd = 32'h1234567;
function [31:0] xs(input [31:0] x); begin x = x ^ (x << 13); x = x ^ (x >> 17); xs = x ^ (x << 5); end endfunction
initial begin
    for (i = 0; i < 3; i = i + 1) for (j = 0; j < 64; j = j + 1) hist[i][j] = 0;
    wait (calib === 1'b1);
    repeat (100) @(posedge ui_clk);
    $display("[lat] calibrated at ui cycle %0d", now);
    // 1. same row, sequential lines
    for (i = 0; i < 16; i = i + 1) begin rd(24'h001000 + i, lat, cls); $display("[lat] seq    line %h: %0d cycles, class %0d", 24'h1000 + i, lat, cls); end
    // 2. same bank, other rows (conflicts)
    for (i = 0; i < 8; i = i + 1) begin rd(24'h002000 + (i << 10), lat, cls); $display("[lat] confl  line %h: %0d cycles, class %0d", 24'h2000 + (i << 10), lat, cls); end
    // 3. write then read the same line, and a read right after 4 writes
    wr(24'h003000); rd(24'h003000, lat, cls); $display("[lat] w->r same line: %0d cycles, class %0d", lat, cls);
    for (i = 0; i < 4; i = i + 1) wr(24'h003010 + i);
    rd(24'h003020, lat, cls); $display("[lat] 4w->r other line same row: %0d cycles", lat);
    // 4. write throughput: 64 back-to-back writes, the same row / random
    t0 = now; for (i = 0; i < 64; i = i + 1) wr(24'h004000 + i); $display("[lat] 64 writes same row: %0d cycles", now - t0);
    t0 = now; for (i = 0; i < 64; i = i + 1) begin rnd = xs(rnd); wr(rnd[23:0] & 24'h7FFFFF); end $display("[lat] 64 writes random: %0d cycles", now - t0);
    // 5. random reads, one at a time: histogram by class; refreshes counted
    refs0 = dm_ref; t0 = now;
    for (i = 0; i < 4000; i = i + 1) begin
        rnd = xs(rnd);
        rd(rnd[23:0] & 24'h7FFFFF, lat, cls);
        hist[cls][lat > 63 ? 63 : lat] = hist[cls][lat > 63 ? 63 : lat] + 1;
    end
    $display("[lat] 4000 random reads in %0d cycles, %0d refreshes", now - t0, dm_ref - refs0);
    // 6. sequential reads over 8 rows (row hits mostly; one per line)
    for (i = 0; i < 1024; i = i + 1) begin
        rd(24'h010000 + i, lat, cls);
        hist[cls][lat > 63 ? 63 : lat] = hist[cls][lat > 63 ? 63 : lat] + 1;
    end
    for (i = 0; i < 3; i = i + 1) begin
        n = 0; for (j = 0; j < 64; j = j + 1) n = n + hist[i][j];
        $write("[lat] class %0d (%s) n=%0d:", i, i == 0 ? "row hit" : i == 1 ? "closed" : "conflict", n);
        for (j = 0; j < 64; j = j + 1) if (hist[i][j] != 0) $write(" %0d:%0d", j, hist[i][j]);
        $write("\n");
    end
    $display("[lat] DFI: act %0d pre %0d prea %0d ref %0d rd %0d wr %0d", dm_act, dm_pre, dm_prea, dm_ref, dm_rd, dm_wr);
    $finish;
end
initial begin #20_000_000; $display("[lat] TIMEOUT"); $finish; end
endmodule
