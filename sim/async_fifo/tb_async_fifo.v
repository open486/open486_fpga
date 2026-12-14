// async_fifo, LUT-RAM and block-RAM modes: random pushes / pops on two unrelated clocks; every word must come out
// once, in order. Run: iverilog -g2012 -DBRAM=0|1 tb_async_fifo.v ../../hw/rtl/port/async_fifo.v && vvp a.out
`timescale 1ns/1ps
`ifndef BRAM
`define BRAM 0
`endif
module tb;
reg wclk = 0, rclk = 0, wrst = 1, rrst = 1;
always #5    wclk = ~wclk;                       // 100 MHz
always #6.15 rclk = ~rclk;                       // 81.3 MHz
reg  [167:0] wd; reg we = 0, re = 0;
wire [167:0] rd; wire full, empty; wire [4:0] wc;
async_fifo #(.WIDTH(168), .ABITS(4), .BRAM(`BRAM)) dut (
    .wr_clk(wclk), .wr_rst(wrst), .wr_en(we), .wr_data(wd), .full(full), .wr_count(wc),
    .rd_clk(rclk), .rd_rst(rrst), .rd_en(re), .rd_data(rd), .empty(empty));
integer nw = 0, nr = 0, err = 0, seed = 1;
function [167:0] val(input integer n); val = { n[31:0], ~n[31:0], n[31:0] * 32'h9E3779B9, 40'hA5A5A5A5A5 ^ n, n[31:0] + 32'd7 }; endfunction
initial begin
    repeat (4) @(posedge wclk); wrst = 0; rrst = 0;
end
always @(posedge wclk) if (!wrst) begin
    if (we && !full) nw = nw + 1;
    we <= ($random(seed) & 3) != 0 && nw < 20000;
    wd <= val(nw);
end
always @(posedge rclk) if (!rrst) begin
    if (re && !empty) begin
        if (rd !== val(nr)) begin if (err < 5) $display("FAIL: word %0d = %h, expected %h", nr, rd, val(nr)); err = err + 1; end
        nr = nr + 1;
    end
    re <= ($random(seed) % 3) != 0;
end
initial begin
    wait (nr == 20000 || $time > 10_000_000);
    #200;
    $display("%0s: BRAM=%0d, %0d written, %0d read, %0d errors", (err == 0 && nr == 20000) ? "PASS" : "FAIL", `BRAM, nw, nr, err);
    $finish;
end
endmodule
