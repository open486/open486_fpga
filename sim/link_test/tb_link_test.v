`timescale 1ps/1ps
// PCI link test: the Arty core and the bridge, joined by a channel model, driven by the real host script
// (tools/link_test.py --sim) through two named pipes. +pipe=BASE  +bad=PS (each edge is random for this long)
// +swap (dn0 / dn1 crossed)  +open=N (up lane N open)  +dead (no bridge clock)
// +loop: no bridge, the Arty's dn[9:0] and dn_clk on jumpers to its up pins (+swap, +open, +dead act on the jumpers)
// +unlock: the up clock's MMCM loses lock while all lanes switch together
module chan #(parameter integer DLY = 2000)(input in, input integer bad, output reg out);
    always @(in) begin
        out <= #(DLY) $random;
        out <= #(DLY + bad / 2) $random;
        out <= #(DLY + bad) in;
    end
    initial out = 0;
endmodule

module tb;
parameter integer T = 20000;                    // link clock period, ps
localparam integer STEPS = 56 * 20, CPB = 8;
reg clk = 0, txc = 0;
always #5000 clk = ~clk;
initial begin #1234; forever #(T / 2) txc = ~txc; end

integer bad; reg swap, dead, loop, unlk; integer opn;
reg [8*200-1:0] base;
integer fi, fo;

wire tx, rst_up, pdn, pup, inc, sbc, sbe, sbo, sbi; reg rx = 1;
wire [17:0] dn, dnr, dnx; wire [9:0] up, upr, upx; wire upc, upcr;

// clocks with phase steps (the MMCMs), each step answered 12 clocks later
integer sd = 0, su = 0; reg fwd = 0, cap = 0; reg [11:0] pd = 0, pu = 0; reg lock_up = 0;
integer dd, du;
always @(posedge clk) begin
    pd <= { pd[10:0], pdn }; pu <= { pu[10:0], pup };
    if (pdn) sd <= sd + (inc ? 1 : -1);
    if (rst_up) su <= 0; else if (pup) su <= su + (inc ? 1 : -1);
end
always @(sd) dd = (((sd % STEPS) + STEPS) % STEPS) * T / STEPS;
always @(su) du = (((su % STEPS) + STEPS) % STEPS) * T / STEPS;
initial begin dd = 0; du = 0; end
always @(posedge txc) begin fwd <= #(dd) 1; fwd <= #(dd + T / 2) 0; end
always @(posedge upcr) begin cap <= #(du) 1; cap <= #(du + T / 2) 0; end
integer seen = 0;
always @(posedge upcr or posedge rst_up) if (rst_up) begin seen = 0; lock_up <= 0; end
    else begin seen = seen + 1; if (unlk && a.same_s[1]) lock_up <= 0; else if (seen > 20) lock_up <= 1; end

lt_arty_core #(.CLKS_PER_BIT(CPB), .SB_HALF(24), .KHZ(1000000000 / T), .STEPS(STEPS)) a (
    .clk(clk), .rx(rx), .tx(tx), .tx_clk(txc), .dn(dn), .up_ck(cap), .up(upx), .lock_dn(1'b1), .lock_up(lock_up),
    .rst_up(rst_up), .ps_en_dn(pdn), .ps_en_up(pup), .ps_inc(inc), .ps_done_dn(pd[11]), .ps_done_up(pu[11] && lock_up),
    .sb_clk(sbc), .sb_en(sbe), .sb_mosi(sbo), .sb_miso(sbi));

// lanes with 0-1.7 ns of skew; the clocks clean
genvar i;
generate for (i = 0; i < 18; i = i + 1) begin : d chan #(.DLY(2000 + 100 * i)) c (.in(dn[i]), .bad(bad), .out(dnr[i])); end
         for (i = 0; i < 10; i = i + 1) begin : u chan #(.DLY(2000 + 150 * i)) c (.in(loop ? (swap ? dn[i < 2 ? 1 - i : i] : dn[i]) : up[i]), .bad(bad), .out(upr[i])); end
endgenerate
assign dnx = swap ? { dnr[17:2], dnr[0], dnr[1] } : dnr;
assign upx = (opn >= 0) ? upr & ~(10'd1 << opn) : upr;
wire dnc; assign #2000 dnc = ~fwd & ~dead & ~loop;
assign #2000 upcr = loop ? ~fwd & ~dead : upc;
lt_bridge b (.arty_on(1'b1), .dn_clk(dnc), .dn(dnx), .up_clk(upc), .up(up), .sb_clk(sbc), .sb_en(sbe), .sb_mosi(sbo), .sb_miso(sbi));

// ---- the UART <-> the pipes: one command, its answer, the next
integer c, k, n; reg [7:0] ch;
task get; begin c = $fgetc(fi); if (c < 0) $finish; ch = c; end endtask
task send(input [7:0] v); begin
    rx = 0; repeat (CPB) @(posedge clk);
    for (k = 0; k < 8; k = k + 1) begin rx = v[k]; repeat (CPB) @(posedge clk); end
    rx = 1; repeat (CPB) @(posedge clk);
end endtask
task recv; begin
    @(negedge tx); repeat (CPB / 2) @(posedge clk);
    for (k = 0; k < 8; k = k + 1) begin repeat (CPB) @(posedge clk); ch[k] = tx; end
    repeat (CPB) @(posedge clk);
    $fwrite(fo, "%c", ch); $fflush(fo);
end endtask
initial begin
    if (!$value$plusargs("bad=%d", bad)) bad = 4000;
    if (!$value$plusargs("open=%d", opn)) opn = -1;
    swap = $test$plusargs("swap"); loop = $test$plusargs("loop"); unlk = $test$plusargs("unlock"); dead = $test$plusargs("dead");
    if (!$value$plusargs("pipe=%s", base)) begin $display("+pipe=BASE"); $finish; end
    fi = $fopen({ base, ".in" }, "rb"); fo = $fopen({ base, ".out" }, "wb");
    repeat (400) @(posedge clk);
    forever begin
        get;
        if (ch == "D") begin
            get; repeat (ch * 1000) @(posedge clk);
            $fwrite(fo, "K"); $fflush(fo);
        end else begin
            n = (ch == "R") ? 4 : 1;
            if (ch == "R") begin send(ch); get; send(ch); end
            else begin send(ch); repeat (5) begin get; send(ch); end end
            repeat (n) recv;
        end
    end
end
endmodule
