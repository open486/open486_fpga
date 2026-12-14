// ide_sd against its previous copy (ide_sd_old: CHS -> LBA multiplies in the K_CALC clock): random geometry
// (management port), random task files (CHS and LBA, all heads / sectors / cylinders) and SEEK (70h) commands, each
// I/O write a few clocks apart as from the CPU; lba, irq and the status / error reads equal every clock.
// sim/margin/run.sh
`timescale 1ns/1ps
module tb_ide_chs_eq;
reg clk = 0; always #5 clk = ~clk;
reg rst_n = 0;
reg ioa = 0, rd = 0, wr = 0; reg [3:0] be = 0; reg [31:0] wd = 0;
reg [2:0] ma = 0; reg mw = 0; reg [31:0] md = 0;
wire [31:0] rd_o, rd_n; wire irq_o, irq_n; wire [7:0] a6_o, a6_n;
wire sclk_o, sclk_n; wire [15:0] sr_o, sr_n; wire ss_o, ss_n;
tri1 cmd_o, cmd_n; tri1 [3:0] dat_o, dat_n;
ide_sd_old #(.CLK_HZ(85_000_000)) o(.clk(clk), .rst_n(rst_n), .irq(irq_o), .io_address(ioa), .io_byteenable(be),
    .io_read(rd), .io_readdata(rd_o), .io_write(wr), .io_writedata(wd), .ide_3f6_read(1'b0), .ide_3f6_readdata(a6_o),
    .ide_3f6_write(1'b0), .ide_3f6_writedata(8'd0), .mgmt_address(ma), .mgmt_write(mw), .mgmt_writedata(md),
    .stat_retries(sr_o), .stat_slow(ss_o), .sd_clk(sclk_o), .sd_cmd(cmd_o), .sd_dat(dat_o));
ide_sd #(.CLK_HZ(85_000_000)) n(.clk(clk), .rst_n(rst_n), .irq(irq_n), .io_address(ioa), .io_byteenable(be),
    .io_read(rd), .io_readdata(rd_n), .io_write(wr), .io_writedata(wd), .ide_3f6_read(1'b0), .ide_3f6_readdata(a6_n),
    .ide_3f6_write(1'b0), .ide_3f6_writedata(8'd0), .mgmt_address(ma), .mgmt_write(mw), .mgmt_writedata(md),
    .stat_retries(sr_n), .stat_slow(ss_n), .sd_clk(sclk_n), .sd_cmd(cmd_n), .sd_dat(dat_n));
integer err = 0, cyc = 0, seeks = 0, chs = 0, bad = 0, lchg = 0; reg [31:0] lba_d;
always @(posedge clk) begin
    cyc <= cyc + 1; lba_d <= o.lba;
    if (rst_n) begin
        if (o.lba !== n.lba || irq_o !== irq_n || (rd && rd_o !== rd_n)) begin
            err = err + 1; if (err < 10) $display("differ at %0d: lba %h / %h irq %b / %b rd %h / %h", cyc, o.lba, n.lba, irq_o, irq_n, rd_o, rd_n); end
        if (o.lba != lba_d) lchg = lchg + 1;
    end
end
task iow(input a, input [3:0] b, input [31:0] d); begin
    @(negedge clk) ioa = a; be = b; wd = d; wr = 1; @(negedge clk) wr = 0; repeat (2 + $urandom % 4) @(negedge clk);
end endtask
task ior(input a, input [3:0] b); begin
    @(negedge clk) ioa = a; be = b; rd = 1; @(negedge clk); @(negedge clk) rd = 0; repeat (2) @(negedge clk);
end endtask
task mg(input [2:0] a, input [31:0] d); begin @(negedge clk) ma = a; md = d; mw = 1; @(negedge clk) mw = 0; end endtask
integer i, g, spt, hds, cyls; reg lbam; reg [3:0] h; reg [15:0] c; reg [7:0] s;
initial begin
    repeat (4) @(negedge clk); rst_n = 1; repeat (4) @(negedge clk);
    for (g = 0; g < 40; g = g + 1) begin
        spt = 1 + $urandom % 63; hds = 1 + $urandom % 16; cyls = 1 + $urandom % 16383;
        mg(3'd1, cyls); mg(3'd2, hds); mg(3'd3, spt); mg(3'd4, spt * hds); mg(3'd5, cyls * hds * spt - ($urandom % 2) * 1000);
        for (i = 0; i < 500; i = i + 1) begin
            lbam = ($urandom % 4) == 0; h = $urandom; c = ($urandom % 2) ? $urandom % cyls : $urandom; s = ($urandom % 3) ? 1 + $urandom % spt : $urandom;
            if ($urandom % 2) iow(1'b0, 4'b1000, { s, 24'd0 });                // sector (1F3)
            if ($urandom % 2) iow(1'b1, 4'b0001, { 24'd0, c[7:0] });           // cylinder low (1F4)
            if ($urandom % 2) iow(1'b1, 4'b0010, { 16'd0, c[15:8], 8'd0 });    // cylinder high (1F5)
            iow(1'b1, 4'b0100, { 8'd0, 1'b1, lbam, 1'b1, 1'b0, h, 16'd0 });    // drive / head (1F6)
            if ($urandom % 2) iow(1'b0, 4'b1000, { s, 24'd0 });
            iow(1'b1, 4'b1000, { 8'h70, 24'd0 });                               // SEEK (1F7)
            seeks = seeks + 1; if (!lbam) chs = chs + 1;
            repeat (6) @(negedge clk);
            if (o.error_reg != 0) bad = bad + 1;
            ior(1'b1, 4'b1000); ior(1'b0, 4'b0010);                             // status, error
        end
    end
    $display("seeks %0d (CHS %0d, aborted %0d), lba changes %0d, errors %0d", seeks, chs, bad, lchg, err);
    $display("RESULT: %s", (err == 0 && chs > 10000 && lchg > 10000 && bad > 100 && bad < seeks - 1000) ? "PASS" : "FAIL");
    $finish;
end
endmodule
