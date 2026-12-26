// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// c3_icache: core 3's instruction cache arrays (build step 4; replaces cpu_icache in c3_mem). 16 KB, 4 ways x 256
// sets x 16-byte lines, physically tagged. Tag + line of each way in block RAM (148 bits), read in the cycle F
// issues a read (`rd`, index `ridx`) and compared the cycle after (`cidx` / `ctag`, registers of F's C stage):
// one read a cycle. Valid bits + tree PLRU per set in LUT RAM. F (c3_mem) does the sequencing: a fill installs
// a line (`fill`: the victim is the first invalid way, else the PLRU one), an invalidation reads the set (`rd`) and
// drops the matching way the cycle after (`inv`), `clr` clears every set (256 cycles; also after reset).
// F guarantees one valid-bit write a cycle (fill, invalidation and a hit's PLRU touch never meet).
module c3_icache(
    input               clk,
    input               rst_n,
    input               rd,
    input       [7:0]   ridx,
    input       [7:0]   cidx,
    input       [19:0]  ctag,
    input               touch,              // a fetch hit is used (PLRU)
    output              hit,
    output      [127:0] line,
    input               inv,                // the compare is an invalidation: drop the matching way
    input               fill,
    input       [7:0]   fidx,
    input       [19:0]  ftag,
    input       [127:0] fline,
    input               clr,
    output              busy,               // clearing
    output reg          clr_done
);
reg  [147:0] ram0 [0:255];
reg  [147:0] ram1 [0:255];
reg  [147:0] ram2 [0:255];
reg  [147:0] ram3 [0:255];
reg  [147:0] q0, q1, q2, q3;
reg  [6:0]   ctl [0:255];                   // { plru[2:0], v3 v2 v1 v0 }
reg          clring;
reg  [7:0]   ccnt;
assign busy = clring;
// (sys100 Q2) ctl is written a clock later, from registers (tag compare -> hit -> its write port was -0.20 at 100 MHz); a
// read of the set in the clock between takes the value on its way
reg          cw_v;
reg  [7:0]   cw_a;
reg  [6:0]   cw_d;
wire [6:0]   c   = (cw_v && cw_a == cidx) ? cw_d : ctl[cidx];
wire         h0  = c[0] && q0[147:128] == ctag, h1 = c[1] && q1[147:128] == ctag;
wire         h2  = c[2] && q2[147:128] == ctag, h3 = c[3] && q3[147:128] == ctag;
assign hit  = h0 || h1 || h2 || h3;
assign line = ({128{h0}} & q0[127:0]) | ({128{h1}} & q1[127:0]) | ({128{h2}} & q2[127:0]) | ({128{h3}} & q3[127:0]);
wire [1:0]   hway = h1 ? 2'd1 : h2 ? 2'd2 : h3 ? 2'd3 : 2'd0;
wire [6:0]   fc  = (cw_v && cw_a == fidx) ? cw_d : ctl[fidx];
wire [1:0]   victim = ~fc[0] ? 2'd0 : ~fc[1] ? 2'd1 : ~fc[2] ? 2'd2 : ~fc[3] ? 2'd3 : (fc[6] ? { 1'b1, fc[5] } : { 1'b0, fc[4] });
function [2:0] plru_touch(input [2:0] p, input [1:0] w);
    plru_touch = w[1] ? { 1'b0, ~w[0], p[0] } : { 1'b1, p[1], ~w[0] };
endfunction
always @(posedge clk) begin
    if(rd) begin q0 <= ram0[ridx]; q1 <= ram1[ridx]; q2 <= ram2[ridx]; q3 <= ram3[ridx]; end
    if(fill && victim == 2'd0) ram0[fidx] <= { ftag, fline };
    if(fill && victim == 2'd1) ram1[fidx] <= { ftag, fline };
    if(fill && victim == 2'd2) ram2[fidx] <= { ftag, fline };
    if(fill && victim == 2'd3) ram3[fidx] <= { ftag, fline };
end
reg          cwe;
reg  [7:0]   cwa;
reg  [6:0]   cwd;
always @(*) begin
    cwe = 1'b0; cwa = cidx; cwd = c;
    if(clring)     begin cwe = 1'b1; cwa = ccnt; cwd = 7'd0; end
    else if(fill)  begin cwe = 1'b1; cwa = fidx; cwd = { plru_touch(fc[6:4], victim), fc[3:0] | (4'd1 << victim) }; end
    else if(inv)   begin cwe = hit; cwd = { c[6:4], c[3:0] & ~{ h3, h2, h1, h0 } }; end
    else if(touch) begin cwe = 1'b1; cwd = { plru_touch(c[6:4], hway), c[3:0] }; end
end
always @(posedge clk or negedge rst_n) if(!rst_n) cw_v <= 1'b0; else cw_v <= cwe;
always @(posedge clk) begin cw_a <= cwa; cw_d <= cwd; end
always @(posedge clk) if(cw_v) ctl[cw_a] <= cw_d;
// synthesis translate_off
reg  [6:0]   ctl_x [0:255];                 // as it was, written in the same clock
always @(posedge clk) if(cwe) ctl_x[cwa] <= cwd;
always @(posedge clk) if(rst_n && ~clring && ((touch || inv) && c !== ctl_x[cidx] || fill && fc !== ctl_x[fidx]))
    $display("[c3] ERROR %0t icache control bits", $time);
// synthesis translate_on
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin clring <= 1'b1; ccnt <= 8'd0; clr_done <= 1'b0; end
    else begin
        clr_done <= 1'b0;
        if(clring) begin ccnt <= ccnt + 8'd1; if(ccnt == 8'd255) begin clring <= 1'b0; clr_done <= 1'b1; end end
        else if(clr) begin clring <= 1'b1; ccnt <= 8'd0; end
    end
end
endmodule
