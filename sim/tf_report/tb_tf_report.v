`timescale 1ns/1ps
module tb;
reg clk = 0, rst_n = 0, trig = 0; always #5 clk = ~clk;
reg [22*32-1:0] data; integer i;
wire done, v; wire [7:0] c; reg rdy = 0;
tf_report #(.NW(22)) u (.clk(clk), .rst_n(rst_n), .trigger(trig), .data(data), .done(done), .out_valid(v), .out_data(c), .out_ready(rdy));
always @(posedge clk) rdy <= v && !rdy && ($random & 1);            // a slow, irregular UART
always @(posedge clk) if (v && rdy) $write("%c", c);
initial begin
    for (i = 0; i < 22; i = i + 1) data[(21 - i)*32 +: 32] = { 8'hA0 + i[7:0], 24'h0BCDEF } ^ i;
    repeat (3) @(posedge clk); rst_n = 1; repeat (3) @(posedge clk); trig = 1;
    wait (done); repeat (5) @(posedge clk);
    $display("\nDONE"); $finish;
end
initial begin #40000000 $display("TIMEOUT"); $finish; end
endmodule
