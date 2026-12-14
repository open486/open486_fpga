// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// ide_sd (retimed K_CHECK / C_CHUNK) against the version before: random geometry, SET MULTIPLE, READ / WRITE (28 / 48,
// single / multiple) and SEEK commands with random LBA / CHS near and past the disk's end and random counts; no card
// (in-range commands wait for it: both are then reset by SRST). After each command every task-file register, the
// status, error and the IRQ line are compared. sim/ide_sd/run_ide_eq.sh [BASE commit].
`timescale 1ns/1ps
module tb;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
reg ioa = 0, rd = 0, wr = 0; reg [3:0] be = 0; reg [31:0] wd = 0;
reg [2:0] ma = 0; reg mw = 0; reg [31:0] md = 0; reg w6 = 0; reg [7:0] d6 = 0;
wire [31:0] rd_o, rd_n; wire irq_o, irq_n; wire [7:0] a6_o, a6_n;
tri1 cmd_o, cmd_n; tri1 [3:0] dat_o, dat_n;
`define PORTS(RD, IRQ, A6, CMD, DAT) (.clk(clk), .rst_n(rst_n), .irq(IRQ), .io_address(ioa), .io_byteenable(be), \
    .io_read(rd), .io_readdata(RD), .io_write(wr), .io_writedata(wd), .ide_3f6_read(1'b0), .ide_3f6_readdata(A6), \
    .ide_3f6_write(w6), .ide_3f6_writedata(d6), .mgmt_address(ma), .mgmt_write(mw), .mgmt_writedata(md), \
    .cp_write(1'b0), .cp_read(1'b0), .cp_a2(1'b0), .cp_a3(1'b0), .cp_wd(32'd0), .cp_rd(), .mn_ta(12'd0), .mn_tq(), \
    .mn_ld(1'b0), .mn_none(1'b0), .mn_idx(8'd0), .mn_ok(), .mn_present(), .mn_cur(), \
    .stat_retries(), .stat_slow(), .sd_clk(), .sd_cmd(CMD), .sd_dat(DAT))
ide_sd_old #(.CLK_HZ(85_000_000)) o `PORTS(rd_o, irq_o, a6_o, cmd_o, dat_o);
ide_sd     #(.CLK_HZ(85_000_000)) n `PORTS(rd_n, irq_n, a6_n, cmd_n, dat_n);
integer err = 0, cmds = 0, aborts = 0, ends = 0;
task iow(input a, input [3:0] b, input [31:0] d); begin
    @(negedge clk) ioa = a; be = b; wd = d; wr = 1; @(negedge clk) wr = 0; repeat (2 + $urandom % 4) @(negedge clk);
end endtask
task cmp_regs(input [8*16:1] what); reg [31:0] x0, x1; begin
    @(negedge clk) ioa = 0; be = 4'b1110; rd = 1; @(negedge clk); @(negedge clk) rd = 0; x0 = rd_o; x1 = rd_n;
    if (x0 !== x1) begin err = err + 1; if (err < 10) $display("%0s: 1F1-1F3 %h / %h", what, x0, x1); end
    repeat (2) @(negedge clk); ioa = 1; be = 4'b1111; rd = 1; @(negedge clk); @(negedge clk) rd = 0; x0 = rd_o; x1 = rd_n;
    if (x0 !== x1) begin err = err + 1; if (err < 10) $display("%0s: 1F4-1F7 %h / %h", what, x0, x1); end
    if (irq_o !== irq_n) begin err = err + 1; if (err < 10) $display("%0s: irq %b / %b", what, irq_o, irq_n); end
    repeat (2) @(negedge clk);
end endtask
task mg(input [2:0] a, input [31:0] d); begin @(negedge clk) ma = a; md = d; mw = 1; @(negedge clk) mw = 0; end endtask
task srst; begin
    @(negedge clk) d6 = 8'h04; w6 = 1; @(negedge clk) w6 = 0; repeat (10) @(negedge clk);
    d6 = 8'h00; w6 = 1; @(negedge clk) w6 = 0; repeat (20) @(negedge clk);
end endtask
integer g, i, spt, hds, cyls, tot; reg [31:0] l; reg [7:0] cmd, cnt; reg lbam, e48;
initial begin
    repeat (4) @(negedge clk); rst_n = 1; repeat (4) @(negedge clk);
    for (g = 0; g < 30; g = g + 1) begin
        spt = 1 + $urandom % 63; hds = 1 + $urandom % 16; cyls = 1 + $urandom % 2000; tot = cyls * hds * spt - ($urandom % 2) * 50;
        mg(3'd1, cyls); mg(3'd2, hds); mg(3'd3, spt); mg(3'd4, spt * hds); mg(3'd5, tot);
        for (i = 0; i < 300; i = i + 1) begin
            if ($urandom % 10 == 0) begin                                      // SET MULTIPLE (1, 2, 4 .. 16, or a bad one)
                iow(1'b0, 4'b0100, { 8'd0, 8'd1 << ($urandom % 6), 16'd0 }); iow(1'b1, 4'b1000, { 8'hC6, 24'd0 });
                repeat (8) @(negedge clk); cmp_regs("SET MULTIPLE");
            end
            lbam = ($urandom % 4) != 0; e48 = ($urandom % 3) == 0;
            l = ($urandom % 2) ? tot - ($urandom % 40) : ($urandom % 4 == 0) ? tot + $urandom % 5 : $urandom % tot;
            cnt = ($urandom % 8 == 0) ? 0 : 1 + $urandom % 40;
            case ($urandom % 6) 0: cmd = 8'h70; 1: cmd = e48 ? 8'h24 : 8'h20; 2, 3: cmd = e48 ? 8'h29 : 8'hC4;
                                4: cmd = e48 ? 8'h34 : 8'h30; default: cmd = e48 ? 8'h39 : 8'hC5; endcase
            if (cmd == 8'h24 || cmd == 8'h29 || cmd == 8'h34 || cmd == 8'h39) begin   // the HOB bytes first
                iow(1'b0, 4'b0100, { 8'd0, 8'd0, 16'd0 }); iow(1'b0, 4'b1000, { l[31:24], 24'd0 });
                iow(1'b1, 4'b0001, 32'd0); iow(1'b1, 4'b0010, 32'd0);
            end
            iow(1'b0, 4'b0100, { 8'd0, cnt, 16'd0 });
            iow(1'b0, 4'b1000, { lbam ? l[7:0] : 8'd1 + l[5:0], 24'd0 });
            iow(1'b1, 4'b0001, { 24'd0, l[15:8] }); iow(1'b1, 4'b0010, { 16'd0, l[23:16], 8'd0 });
            iow(1'b1, 4'b0100, { 8'd0, 1'b1, lbam, 1'b1, 1'b0, l[27:24], 16'd0 });
            iow(1'b1, 4'b1000, { cmd, 24'd0 }); cmds = cmds + 1;
            repeat (60) @(negedge clk);
            if (o.error_reg == 8'h04) aborts = aborts + 1;
            if (o.k == 0 && o.error_reg == 8'h04 && o.cylinder == tot[23:8]) ends = ends + 1;
            cmp_regs("command");
            srst; cmp_regs("after SRST");
        end
    end
    $display("commands %0d, aborted %0d (end reported ~%0d), differences %0d", cmds, aborts, ends, err);
    $display("RESULT: %s", (err == 0 && aborts > 500 && cmds - aborts > 500) ? "PASS" : "FAIL");
    $finish;
end
endmodule
