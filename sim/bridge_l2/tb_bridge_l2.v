// tb_bridge_l2: ddr3_bridge with its L2 (a small one: L2_IDX_BITS = IB, so lines are evicted) against a reference
// copy of memory: random single reads and writes and 1-4 beat bursts (spanning two lines or not) over a few hot
// lines and the whole small space, write combining on, the MIG app interface a behavioural model with random
// app_rdy / app_wdf_rdy and read latency on its own clock. Every read beat is checked; L2 hits and misses counted.
// Prints "tb_bridge_l2: PASS" or "tb_bridge_l2: FAIL (n)".  -DNOPS=n operations (default 200000).
`timescale 1ns/1ps
`ifndef NOPS
`define NOPS 200000
`endif
`ifndef IB
`define IB 6
`endif
module tb_bridge_l2;
reg clk = 0, rst_n = 0, ui_rst = 1;
always #5.2 clk = ~clk;                          // ~96 MHz
`ifdef DDR1CLK
wire ui_clk = clk;
`else
reg ui_clk = 0;
always #3.3 ui_clk = ~ui_clk;
`endif
localparam ML = 1024;                            // lines of memory used (16 KB), addresses wrap into it
reg [127:0] mem [0:ML-1];                        // the MIG's memory
reg [7:0]   refm [0:ML*16-1];                    // the reference (system side)
integer i, errors = 0, reads = 0, writes = 0, rbeats = 0, nhit = 0, nmiss = 0;
`ifndef SEED
`define SEED 0
`endif
`ifndef PF
`define PF 1
`endif
reg [31:0] rnd = 32'h1234_5679 + 32'h9E37_79B9 * `SEED;
function [31:0] xs(input [31:0] x); begin x = x ^ (x << 13); x = x ^ (x >> 17); xs = x ^ (x << 5); end endfunction

reg  [31:0] address = 0, writedata = 0;
reg  [3:0]  byteenable = 0;
reg         read = 0, write = 0;
reg  [2:0]  burstcount = 1;
wire        waitrequest, readdatavalid, l2_hit, l2_miss;
wire [31:0] readdata;
wire [27:0] app_addr; wire [2:0] app_cmd; wire app_en, app_wdf_wren, app_wdf_end;
wire [127:0] app_wdf_data; wire [15:0] app_wdf_mask;
reg  app_rdy = 0, app_wdf_rdy = 0, app_rd_data_valid = 0;
reg  [127:0] app_rd_data = 0;

ddr3_bridge #(.L2(1), .L2_IDX_BITS(`IB), .PF(`PF)) dut (.clk(clk), .rst_n(rst_n), .wc_en(1'b1),
    .address(address), .byteenable(byteenable), .read(read), .write(write), .writedata(writedata),
    .burstcount(burstcount), .waitrequest(waitrequest), .readdatavalid(readdatavalid), .readdata(readdata),
    .ui_clk(ui_clk), .ui_rst(ui_rst), .app_addr(app_addr), .app_cmd(app_cmd), .app_en(app_en), .app_rdy(app_rdy),
    .app_wdf_data(app_wdf_data), .app_wdf_mask(app_wdf_mask), .app_wdf_wren(app_wdf_wren), .app_wdf_end(app_wdf_end),
    .app_wdf_rdy(app_wdf_rdy), .app_rd_data(app_rd_data), .app_rd_data_valid(app_rd_data_valid),
    .sc_req(1'b0), .sc_line(24'd0), .sc_ack(), .sc_data_valid(), .sc_data(), .l2_hit(l2_hit), .l2_miss(l2_miss));

always @(posedge clk) if (rst_n) begin nhit = nhit + (l2_hit === 1'b1); nmiss = nmiss + (l2_miss === 1'b1); end

// ---- MIG model (ui_clk): commands in order; a write needs its data (wdf, same cycle or later); reads queued with
// a random delay, returned in order
reg [31:0] mr = 32'h0BAD_F00D;
reg [27:0] rq_a [0:63]; integer rq_t [0:63]; integer rq_w = 0, rq_r = 0, uclk = 0;
reg wd_have = 0, wc_have = 0; reg [127:0] wd_d; reg [15:0] wd_m; reg [27:0] wc_a;
integer b;
always @(posedge ui_clk) begin
    uclk = uclk + 1;
    mr = xs(mr);
    if (!ui_rst) begin
        // write data FIFO of one entry
        if (app_wdf_wren && app_wdf_rdy) begin wd_have = 1; wd_d = app_wdf_data; wd_m = app_wdf_mask; end
        if (app_en && app_rdy) begin
            if (app_cmd == 3'd0) begin wc_have = 1; wc_a = app_addr; end
            else begin
                rq_a[rq_w % 64] = app_addr; rq_t[rq_w % 64] = uclk + 4 + (mr[7:0] % 24); rq_w = rq_w + 1;
            end
        end
        if (wc_have && wd_have) begin               // a write commits once both its command and data are in
            for (b = 0; b < 16; b = b + 1)
                if (!wd_m[b]) mem[(wc_a >> 3) % ML][b*8 +: 8] = wd_d[b*8 +: 8];
            wc_have = 0; wd_have = 0;
        end
        app_rd_data_valid <= 0;
        if (rq_r != rq_w && rq_t[rq_r % 64] <= uclk && mr[9]) begin
            app_rd_data_valid <= 1; app_rd_data <= mem[(rq_a[rq_r % 64] >> 3) % ML]; rq_r = rq_r + 1;
        end
        app_rdy     <= mr[12:10] != 0 && (rq_w - rq_r) < 60 && !wc_have;
        app_wdf_rdy <= !wd_have && mr[14:13] != 0;
    end
end

// ---- system side
reg [31:0] exp_q [0:7]; integer eq_w = 0, eq_r = 0;
always @(posedge clk) if (readdatavalid) begin
    rbeats = rbeats + 1;
    if (eq_r == eq_w) begin errors = errors + 1; $display("FAIL: extra read beat %h", readdata); end
    else begin
        if (readdata !== exp_q[eq_r % 8]) begin
            errors = errors + 1;
            if (errors < 10) $display("FAIL t=%0t: read %h, expected %h", $time, readdata, exp_q[eq_r % 8]);
        end
        eq_r = eq_r + 1;
    end
end

function [31:0] rdw(input [31:0] a);
    rdw = { refm[(a + 3) % (ML*16)], refm[(a + 2) % (ML*16)], refm[(a + 1) % (ML*16)], refm[a % (ML*16)] };
endfunction

integer op, nb, k, kk, hot, seq = 0; reg [31:0] sq = 0;
integer c_iss = 0, c_inj = 0, c_bad = 0, c_same = 0, c_force = 0;
always @(posedge clk) if (rst_n) begin
    c_iss = c_iss + dut.pf_push; c_inj = c_inj + dut.pf_inj; c_bad = c_bad + (dut.w2_fill && dut.pf_bad); c_force = c_force + (dut.w2_v && dut.w2_conf);
    c_same = c_same + (dut.state == 9 && !dut.l2_same && dut.pf_same);
end
reg [31:0] a;
initial begin
    for (i = 0; i < ML; i = i + 1) begin
        rnd = xs(rnd); mem[i][31:0] = rnd; rnd = xs(rnd); mem[i][63:32] = rnd;
        rnd = xs(rnd); mem[i][95:64] = rnd; rnd = xs(rnd); mem[i][127:96] = rnd;
        for (k = 0; k < 16; k = k + 1) refm[i*16 + k] = mem[i][k*8 +: 8];
    end
    repeat (10) @(posedge ui_clk); ui_rst = 0;
    repeat (10) @(posedge clk); rst_n = 1;
    hot = 0;
    for (op = 0; op < `NOPS; op = op + 1) begin
        rnd = xs(rnd);
        // addresses: 3/4 within 8 hot lines (two of them share an L2 index: conflict misses), 1/4 anywhere
        if (rnd[1:0] != 0) a = 32'h100 + 16 * ((rnd[4:2] < 6) ? rnd[4:2] : (rnd[4:2] + (1 << `IB) - 6)) + 4 * rnd[9:8];
        else a = 16 * (rnd[21:8] % ML) + 4 * rnd[23:22];
        a = a % (ML*16);
        rnd = xs(rnd);
        nb = (rnd[3:2] == 0) ? 1 + rnd[5:4] : 1;
        // runs of whole lines in order, with single writes to the line just ahead mixed in
        if (seq == 0 && rnd[12:8] == 0) begin seq = 4 + rnd[17:13]; sq = a & 32'hFFFFFFF0; end
        if (seq != 0) begin
            if (rnd[19:18] == 0) begin a = (sq + 16 * rnd[20] + 4 * rnd[22:21]) % (ML*16); nb = 1; rnd[0] = 0; end
            else begin a = sq; nb = 4; rnd[0] = 1; sq = (sq + 16) % (ML*16); seq = seq - 1; end
        end
        @(negedge clk);
        address = a; burstcount = nb;
        if (rnd[0]) begin                         // read
            for (k = 0; k < nb; k = k + 1) begin exp_q[eq_w % 8] = rdw(a + 4*k); eq_w = eq_w + 1; end
            read = 1; reads = reads + 1;
            @(posedge clk); while (waitrequest) @(posedge clk);
            @(negedge clk) read = 0;
            while (eq_r != eq_w) @(negedge clk);
        end else begin                            // write, nb beats
            for (k = 0; k < nb; k = k + 1) begin
                rnd = xs(rnd);
                writedata = rnd; byteenable = (rnd[31:28] == 0) ? 4'h0 : rnd[27:24];
                for (kk = 0; kk < 4; kk = kk + 1) if (byteenable[kk]) refm[(a + 4*k + kk) % (ML*16)] = writedata[kk*8 +: 8];
                write = 1;
                @(posedge clk); while (waitrequest) @(posedge clk);
                @(negedge clk);
            end
            write = 0; writes = writes + 1;
        end
        rnd = xs(rnd);
        if (rnd[2:0] == 0) repeat (rnd[7:3]) @(negedge clk);
    end
    repeat (200) @(negedge clk);
    $display("reads %0d (%0d beats), writes %0d, L2 hits %0d misses %0d, errors %0d", reads, rbeats, writes, nhit, nmiss, errors);
    $display("fetch ahead: asked %0d, filled %0d (dropped %0d), taken over %0d, write right behind a fill %0d", c_iss, c_inj, c_bad, c_same, c_force);
    if (errors == 0 && nhit > 1000 && nmiss > 1000) $display("tb_bridge_l2: PASS");
    else $display("tb_bridge_l2: FAIL (%0d)", errors);
    $finish;
end
initial begin #400000000; $display("tb_bridge_l2: FAIL (timeout, %0d reads %0d writes)", reads, writes); $finish; end
endmodule
