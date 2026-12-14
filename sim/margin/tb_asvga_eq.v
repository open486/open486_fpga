// asvga against its previous copy (asvga_old: start_offset one clock after the registers): random register writes
// (index 0-9 / 20h-24h, values biased to small widths / offsets), every output equal each clock; start_offset equal
// too, except the clock after a VIRT_WIDTH / BPP change, where it is the old one's previous value (one clock late).
// sim/margin/run.sh
`timescale 1ns/1ps
module tb_asvga_eq;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
reg [15:0] a; reg [3:0] be; reg wr, rd_; reg [31:0] wd;
wire [31:0] rd_o, rd_n; wire sel_o, sel_n, en_o, en_n, d8_o, d8_n, we_o, we_n;
wire [15:0] xr_o, xr_n, yr_o, yr_n, vw_o, vw_n; wire [7:0] bp_o, bp_n, ow_o, ow_n, wb_o, wb_n;
wire [23:0] so_o, so_n; wire [17:0] st_o, st_n; wire [79:0] ps_o, ps_n;
asvga_old o(.clk(clk), .rst_n(rst_n), .io_address(a), .io_byteenable(be), .io_read(rd_), .io_write(wr),
    .io_writedata(wd), .io_readdata(rd_o), .sel(sel_o), .enabled(en_o), .dac8(d8_o), .xres(xr_o), .yres(yr_o),
    .bpp(bp_o), .virt_width(vw_o), .start_offset(so_o), .stride(st_o), .offw_cnt(ow_o), .pos(ps_o), .win_en(we_o),
    .win_bank(wb_o));
asvga n(.clk(clk), .rst_n(rst_n), .io_address(a), .io_byteenable(be), .io_read(rd_), .io_write(wr),
    .io_writedata(wd), .io_readdata(rd_n), .sel(sel_n), .enabled(en_n), .dac8(d8_n), .xres(xr_n), .yres(yr_n),
    .bpp(bp_n), .virt_width(vw_n), .start_offset(so_n), .stride(st_n), .offw_cnt(ow_n), .pos(ps_n), .win_en(we_n),
    .win_bank(wb_n));
reg [23:0] so_d; reg [15:0] vw_d, vw_d2; reg [7:0] bp_d, bp_d2; integer err = 0, cyc = 0, so_chg = 0, late = 0;
function [15:0] rv; input integer k; begin
    case ($urandom % 4)
    0: rv = $urandom % 16; 1: rv = $urandom % 2048; 2: rv = { 8'd0, 3'd0, 5'b0 } | (8 << ($urandom % 3)) | ($urandom%2 ? 0 : 0);
    default: rv = $urandom; endcase end endfunction
task wreg(input [15:0] idx, input [15:0] v); begin
    @(negedge clk) a = 16'h1CC; be = 4'b1100; wd = { idx, 16'd0 }; wr = 1;
    @(negedge clk) be = 4'b1000; wd = { v[7:0], 24'd0 };
    @(negedge clk) a = 16'h1D0; be = 4'b0001; wd = { 24'd0, v[15:8] };
    @(negedge clk) wr = 0;
    repeat ($urandom % 4) @(negedge clk);
end endtask
always @(posedge clk) begin
    so_d <= so_o; vw_d <= vw_o; bp_d <= bp_o; vw_d2 <= vw_d; bp_d2 <= bp_d; cyc <= cyc + 1;
    if (rst_n && cyc > 4) begin
        if (vw_d != vw_d2 || bp_d != bp_d2) begin           // the clock the old one takes a width change: one late
            if (so_n !== so_d) begin err = err + 1; if (err < 10) $display("start_offset %h vs old's previous %h at %0d", so_n, so_d, cyc); end
            if (so_d != so_o) late = late + 1;
        end else if (so_n !== so_o) begin err = err + 1; if (err < 10) $display("start_offset %h vs old %h at %0d", so_n, so_o, cyc); end
        if (so_o != so_d) so_chg = so_chg + 1;
        if ({ rd_o, sel_o, en_o, d8_o, xr_o, yr_o, bp_o, vw_o, st_o, ow_o, ps_o, we_o, wb_o } !==
            { rd_n, sel_n, en_n, d8_n, xr_n, yr_n, bp_n, vw_n, st_n, ow_n, ps_n, we_n, wb_n }) begin
            err = err + 1; if (err < 10) $display("outputs differ at %0d", cyc); end
    end
end
integer i; reg [15:0] idx;
initial begin
    a = 0; be = 0; wr = 0; rd_ = 0; wd = 0;
    repeat (4) @(negedge clk); rst_n = 1;
    for (i = 0; i < 40000; i = i + 1) begin
        case ($urandom % 10) 0: idx = 3; 1, 2: idx = 6; 3, 4: idx = 8; 5, 6: idx = 9; 7: idx = 4;
        8: idx = $urandom % 11; default: idx = 16'h20 + $urandom % 5; endcase
        if (idx == 3) wreg(idx, ($urandom % 2) ? (8 << ($urandom % 3)) : (($urandom % 2) ? 15 : 24));
        else wreg(idx, ($urandom % 3 == 0) ? $urandom : ($urandom % 2048));
    end
    repeat (8) @(negedge clk);
    $display("start_offset changes %0d (one clock late %0d), errors %0d", so_chg, late, err);
    $display("RESULT: %s", (err == 0 && so_chg > 1000 && late > 100) ? "PASS" : "FAIL");
    $finish;
end
endmodule
