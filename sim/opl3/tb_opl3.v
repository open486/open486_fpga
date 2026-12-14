// opl3.v against a register-write script (see ref_opl3.c for the format): the writes go
// through the chip's ports between samples, each "s n" ticks n samples; prints one
// "left right" line per sample to +out=<file>.
`timescale 1ns/1ps
module tb_opl3;
reg clk = 1'b0, rst_n = 1'b0;
always #10 clk = ~clk;
reg        wr = 1'b0, tick = 1'b0;
reg  [1:0] a = 2'd0;
reg  [7:0] din = 8'd0;
wire [7:0] status;
wire signed [15:0] ol, orr;
wire       ov;

opl3 #(.CLK_HZ(50_000_000)) dut (.clk(clk), .rst_n(rst_n), .wr(wr), .a(a), .din(din), .status(status),
    .tick(tick), .out_l(ol), .out_r(orr), .out_valid(ov));

task w(input [8:0] r, input [7:0] v);
    begin
        @(negedge clk); wr = 1'b1; a = { r[8], 1'b0 }; din = r[7:0];
        @(negedge clk); a = { r[8], 1'b1 }; din = v;
        @(negedge clk); wr = 1'b0;
    end
endtask

integer fi, fo, rc, n, c, cnt, dump, k;
reg [8*256-1:0] fn_in, fn_out;
reg [31:0] r_, v_;
reg [7:0] ch;
initial begin
    if (!$value$plusargs("cmd=%s", fn_in) || !$value$plusargs("out=%s", fn_out)) begin
        $display("usage: +cmd=<script> +out=<samples>"); $finish;
    end
    fi = $fopen(fn_in, "r"); fo = $fopen(fn_out, "w");
    if (fi == 0 || fo == 0) begin $display("cannot open files"); $finish; end
    if (!$value$plusargs("dump=%d", dump)) dump = -1;
    cnt = 0;
    repeat (5) @(negedge clk); rst_n = 1'b1;
    repeat (600) @(negedge clk);               // register / state clearing
    while (!$feof(fi)) begin
        c = $fgetc(fi);
        if (c == "w") begin
            rc = $fscanf(fi, " %h %h", r_, v_);
            w(r_[8:0], v_[7:0]);
        end else if (c == "s") begin
            rc = $fscanf(fi, " %d", n);
            while (n > 0) begin
                @(negedge clk); tick = 1'b1; @(negedge clk); tick = 1'b0;
                while (!ov) @(negedge clk);
                $fwrite(fo, "%0d %0d\n", ol, orr);
                if (cnt == dump)                    // operator state, as in ref_opl3 DUMP=
                    for (k = 0; k < 36; k = k + 1)
                        $display("op %2d phase %05x env %03x stage %0d out %0d", k, dut.st[k][55:37],
                                 dut.st[k][36:28], dut.st[k][27:26], $signed(dut.st[k][25:13]));
                cnt = cnt + 1;
                n = n - 1;
            end
        end else if (c != "\n" && c != -1) begin
            while (c != "\n" && c != -1) c = $fgetc(fi);    // comment / blank
        end
    end
    $fclose(fo);
    $finish;
end
endmodule
