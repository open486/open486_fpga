// tb_lite_rw: data integrity of the MIG app interface on LiteDRAM (ddr3_lite_app + the real controller, LITE_SIM's
// model): random reads and writes the way ddr3_bridge issues them (command and data in any order, the next command
// right behind), random byte masks (some all-masked), lines in one row, one bank, and across banks (the mapping's
// XOR bits). Every read is checked against a reference copy; the model warns if a read is accepted while a write's
// data is outstanding (that would make its read-at-accept wrong). Prints the write throughput too.
`timescale 1ns/1ps
module tb_lite_rw;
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
localparam NL = 4096;                           // reference lines (pool of addresses below)
reg [127:0] ref_m [0:NL-1];
reg [23:0]  pool [0:NL-1];
reg [11:0]  rq [0:255];                         // reads in flight (pool index), in order
reg [127:0] rq_x [0:255];                       // ... and what each must return (the reference when it was issued)
integer rq_w = 0, rq_r = 0, errors = 0, reads = 0, writes = 0, i, now = 0;
reg [31:0] rnd = 32'h2468ACE1;
function [31:0] xs(input [31:0] x); begin x = x ^ (x << 13); x = x ^ (x >> 17); xs = x ^ (x << 5); end endfunction
always @(posedge ui_clk) now <= now + 1;
always @(posedge ui_clk) if (app_rd_data_valid) begin
    if (rq_r == rq_w) begin $display("FAIL: read data with no read in flight"); errors = errors + 1; end
    else begin
        if (app_rd_data !== rq_x[rq_r % 256]) begin
            if (errors < 10) $display("FAIL: line %h read %h want %h", pool[rq[rq_r % 256]], app_rd_data, rq_x[rq_r % 256]);
            errors = errors + 1;
        end
        rq_r = rq_r + 1;
    end
end
// one transfer: command now, data before / with / after it (as the bridge may), the next starts right away
task op(input w, input [11:0] k, input [15:0] mask, input [127:0] d, input integer dsk);
    integer b;
    begin
        @(negedge ui_clk); app_addr = { 1'b0, pool[k], 3'b000 }; app_cmd = w ? 3'b000 : 3'b001; app_en = 1'b1;
        if (w && dsk == 0) begin app_wdf_wren = 1'b1; app_wdf_data = d; app_wdf_mask = mask; end
        fork
            begin @(posedge ui_clk); while (!app_rdy) @(posedge ui_clk);
                  if (!w) begin rq[rq_w % 256] = k; rq_x[rq_w % 256] = ref_m[k]; rq_w = rq_w + 1; end
                  @(negedge ui_clk); app_en = 1'b0; end
            if (w) begin
                if (dsk != 0) begin repeat (dsk) @(negedge ui_clk); app_wdf_wren = 1'b1; app_wdf_data = d; app_wdf_mask = mask; end
                @(posedge ui_clk); while (!app_wdf_rdy) @(posedge ui_clk);
                for (b = 0; b < 16; b = b + 1) if (!mask[b]) ref_m[k][b*8 +: 8] = d[b*8 +: 8];
                @(negedge ui_clk); app_wdf_wren = 1'b0;
            end
        join
        if (w) writes = writes + 1; else reads = reads + 1;
    end
endtask
integer t0, n, k, kind;
reg [15:0] m;
initial begin
    // the pool: 1024 lines of one row run, 1024 in one bank (other rows), 2048 spread (XOR bits, 1 MB apart)
    for (i = 0; i < NL; i = i + 1) begin
        rnd = xs(rnd);
        pool[i] = i < 1024 ? 24'h010000 + i : i < 2048 ? 24'h020000 + ((i - 1024) << 10) :
                  (i & 1) ? 24'h300000 + (i - 2048) * 24'h111 : 24'h200000 + (i - 2048) * 24'h111;   // (unique, apart from the others)
        ref_m[i] = 128'd0;
    end
    for (i = 0; i < NL; i = i + 1) for (k = i + 1; k < NL; k = k + 1)
        if (pool[i] == pool[k]) begin $display("TB ERROR: pool %0d and %0d both line %h", i, k, pool[i]); $finish; end
    wait (calib === 1'b1);
    repeat (100) @(posedge ui_clk);
    // the model's memory starts at zero; so does the reference
    // throughput: 256 full writes in one row, back to back
    t0 = now; for (i = 0; i < 256; i = i + 1) op(1, i, 16'h0000, { 4{ 8'hA5, pool[i] } }, 0);
    while (rq_r != rq_w) @(posedge ui_clk);
    $display("[rw] 256 writes, one row: %0d ui", now - t0);
    t0 = now; for (i = 0; i < 256; i = i + 1) op(1, 2048 + i, 16'h0000, { 4{ 8'h3C, pool[2048 + i] } }, 0);
    $display("[rw] 256 writes, spread: %0d ui", now - t0);
    // random mix
    for (n = 0; n < 60000; n = n + 1) begin
        rnd = xs(rnd); k = rnd[11:0];
        rnd = xs(rnd); kind = rnd[3:0];
        m = (kind == 0) ? 16'hFFFF : (kind < 4) ? rnd[31:16] : 16'h0000;
        rnd = xs(rnd);
        op(kind < 9, k, m, { rnd, xs(rnd), xs(rnd + 1), xs(rnd + 2) }, (kind == 5) ? 3 : (kind == 6) ? 1 : 0);
    end
    // read everything back
    for (k = 0; k < NL; k = k + 1) op(0, k, 16'h0, 128'd0, 0);
    repeat (2000) @(posedge ui_clk);
    if (rq_r != rq_w) begin $display("FAIL: %0d reads never answered", rq_w - rq_r); errors = errors + 1; end
    $display("[rw] %0d writes, %0d reads, %0d errors", writes, reads, errors);
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL");
    $finish;
end
endmodule
