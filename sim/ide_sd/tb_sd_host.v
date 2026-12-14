// sd_host against sim/common/sd_card_model.v: init, read streams (with clock stops at rd_limit), write streams and
// read-back, injected CRC errors (retries), no card (init fails, no hang), the card's size from the CSD (CMD9).
// Plusargs: +half=N (run clock), +nocard, and the card model's (+sd_sdsc, +sd_badrd=N, +sd_badwr=N, +sd_nac=N,
// +sd_blocks=N, +sd_rbl=N, +sd_nocsd, +sd_badcsd). Prints PASS / FAIL.
`timescale 1ns/1ps
module tb;
parameter CLK3 = 0;                                     // -Ptb.CLK3=1: the stretched fast clock (clk / 3, above 50 MHz)
parameter CLK4 = 0;                                     // -Ptb.CLK4=1: both halves stretched (clk / 4, above 75 MHz)
reg clk = 0, rst_n = 0;
always #10 clk = ~clk;                                   // 50 MHz

wire sd_clk, sd_cmd;
wire [3:0] sd_dat;
pullup (sd_cmd); pullup (sd_dat[0]); pullup (sd_dat[1]); pullup (sd_dat[2]); pullup (sd_dat[3]);

reg  [7:0]  run_half = 8'd1;
reg         req_init = 0, req_rd = 0, req_wr = 0, req_stop = 0;
reg  [31:0] req_lba = 0, rd_limit = 0;
wire        ready, card_ok, init_done, rd_open, wr_open;
wire        rd_we, rd_done, rd_ok, wr_done, wr_ok;
wire [6:0]  rd_wa, wr_ra;
wire [31:0] rd_wd;
reg  [31:0] wr_rd;
integer     wr_cnt = 0;                                 // blocks waiting in the buffer
wire        wr_avail = wr_cnt != 0;
wire [15:0] stat_retries;
wire        csd_ok, card_ccs;
wire [28:0] csd;

// LIMREG: rd_limit one clock late, registered as ide_sd does it (85 MHz)
`ifdef LIMREG
reg  [31:0] rd_limit_h = 0;
always @(posedge clk) rd_limit_h <= rd_limit;
`else
wire [31:0] rd_limit_h = rd_limit;
`endif
sd_host #(.TO_RD(24'd400000), .TO_BUSY(25'd800000), .CLK3(CLK3), .CLK4(CLK4)) dut (
    .clk(clk), .rst_n(rst_n), .run_half(run_half),
    .req_init(req_init), .req_rd(req_rd), .req_wr(req_wr), .req_stop(req_stop), .req_lba(req_lba),
    .ready(ready), .card_ok(card_ok), .init_done(init_done), .rd_open(rd_open), .wr_open(wr_open),
    .rd_limit(rd_limit_h), .rd_we(rd_we), .rd_wa(rd_wa), .rd_wd(rd_wd), .rd_done(rd_done), .rd_ok(rd_ok),
    .wr_avail(wr_avail), .wr_ra(wr_ra), .wr_rd(wr_rd), .wr_done(wr_done), .wr_ok(wr_ok),
    .stat_retries(stat_retries), .csd_ok(csd_ok), .csd(csd), .card_ccs(card_ccs),
    .sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat)
);

// the run clock's shortest high / low halves after init (system clocks): the SD clock's ceiling
integer hcnt = 0, lcnt = 0, hmin = 999, lmin = 999;
reg     sdc_d = 0, inited = 0;
always @(posedge clk) begin
    sdc_d <= sd_clk;
    if (init_done) inited <= 1'b1;
    if (sd_clk) hcnt <= hcnt + 1; else lcnt <= lcnt + 1;
    if (sd_clk != sdc_d) begin
        if (inited && !sd_clk && hcnt > 0 && hcnt < hmin) hmin = hcnt;
        if (inited &&  sd_clk && lcnt > 0 && lcnt < lmin) lmin = lcnt;
        if (sd_clk) lcnt <= 0; else hcnt <= 0;
    end
end
final $display("SDCLK: shortest high %0d, low %0d system clocks after init", hmin, lmin);

`ifndef NOCARD
sd_card_model #(.MEM_BYTES(256*1024)) card (.sd_clk(sd_clk), .sd_cmd(sd_cmd), .sd_dat(sd_dat));
function [7:0] pat(input integer a); pat = (a * 13 + (a >> 9) * 7 + 3) & 8'hFF; endfunction
integer i;
initial for (i = 0; i < 256*1024; i = i + 1) card.mem[i] = pat(i);
`endif

// the IDE side's buffer: 32 slots of 128 words
reg [31:0] buf0 [0:4095];
reg [4:0]  rslot = 0, wslot = 0;
always @(posedge clk) begin
    if (rd_we) buf0[{ rslot, rd_wa }] <= rd_wd;
    if (rd_done && rd_ok) rslot <= rslot + 5'd1;
    wr_rd <= buf0[{ wslot, wr_ra }];
    if (wr_done && wr_ok) begin wslot <= wslot + 5'd1; wr_cnt <= wr_cnt - 1; end
end
integer nrd = 0, nwr = 0, nbad = 0;
always @(posedge clk) begin
    if (rd_done) begin if (rd_ok) nrd = nrd + 1; else nbad = nbad + 1; end
    if (wr_done) begin if (wr_ok) nwr = nwr + 1; else nbad = nbad + 1; end
end

integer errors = 0, k, w, t0;
reg [63:0] cap;
reg [31:0] exp;
task pulse(input integer which);               // 0 init, 1 read, 2 write, 3 stop
    begin
        @(posedge clk); while (!ready) @(posedge clk);
        #1 case (which) 0: req_init = 1; 1: req_rd = 1; 2: req_wr = 1; default: req_stop = 1; endcase
        @(posedge clk); #1 req_init = 0; req_rd = 0; req_wr = 0; req_stop = 0;
    end
endtask
task wait_ready; begin @(posedge clk); @(posedge clk); while (!ready) @(posedge clk); end endtask
task check_slots(input integer first_slot, input integer lba0, input integer n);
    integer s, j, b; reg [31:0] e;
    begin
        for (s = 0; s < n; s = s + 1)
            for (j = 0; j < 128; j = j + 1) begin
                b = (lba0 + s) * 512 + j * 4;
`ifndef NOCARD
                e = { card.mem[b + 3], card.mem[b + 2], card.mem[b + 1], card.mem[b] };
`else
                e = 0;
`endif
                if (buf0[((first_slot + s) % 32) * 128 + j] !== e) begin
                    if (errors < 10) $display("FAIL: slot %0d word %0d = %08h, card %08h", (first_slot + s) % 32, j,
                                              buf0[((first_slot + s) % 32) * 128 + j], e);
                    errors = errors + 1;
                end
            end
    end
endtask

initial begin
    if ($value$plusargs("half=%d", k)) run_half = k;
    repeat (5) @(posedge clk); rst_n = 1;
    @(posedge init_done);
`ifdef NOCARD
    if (card_ok) begin $display("FAIL: card_ok with no card"); errors = errors + 1; end
    pulse(1);                                        // ignored without a card
    repeat (1000) @(posedge clk);
    if (rd_open) begin $display("FAIL: read stream opened with no card"); errors = errors + 1; end
    $display("%0s: no card: init failed cleanly at %0t", errors ? "FAIL" : "PASS", $time);
    $finish;
`else
    if (!card_ok) begin $display("FAIL: init"); $finish; end
    $display("init ok at %0t (ccs %0d)", $time, dut.ccs);
    // ---- the card's size from the CSD, as the BIOS works it out (bios/sys/disk.S)
    if (card.nocsd || card.badcsd) begin
        if (csd_ok) begin $display("FAIL: csd_ok without a (good) CSD"); errors = errors + 1; end
        else $display("no CSD / bad CRC: csd_ok 0, init went on");
    end else begin
        if (!csd_ok) begin $display("FAIL: no CSD"); errors = errors + 1; end
        cap = card_ccs ? ({ 42'd0, csd[22:1] } + 64'd1) << 10
                       : ({ 52'd0, csd[26:15] } + 64'd1) << (csd[2:0] + 8 + csd[28:27] - 7);
        if (card_ccs != !card.sdsc || cap != card.blocks) begin
            $display("FAIL: CSD size %0d blocks (ccs %0d), the card has %0d", cap, card_ccs, card.blocks); errors = errors + 1;
        end else $display("CSD: %0d blocks (ccs %0d)", cap, card_ccs);
    end
    // ---- read 5 blocks from 10, park, then 5 more
    req_lba = 10; rd_limit = 15;
    pulse(1);
    while (nrd < 5) @(posedge clk);
    t0 = $time;
    repeat (3000) @(posedge clk);
    if (nrd != 5) begin $display("FAIL: read past rd_limit (%0d blocks)", nrd); errors = errors + 1; end
    if (!dut.park) begin $display("FAIL: not parked"); errors = errors + 1; end
    rd_limit = 20;
    while (nrd < 10) @(posedge clk);
    repeat (200) @(posedge clk);
    pulse(3); wait_ready;
    if (rd_open) begin $display("FAIL: still open after stop"); errors = errors + 1; end
    check_slots(0, 10, 10);
    $display("read 10 blocks, retries %0d, at %0t", stat_retries, $time);
    // ---- write 8 blocks at 100 from slots 10..17 (the data read above, xored): 3 ready at once, then the rest
    for (k = 0; k < 8 * 128; k = k + 1) buf0[(10 + k / 128) * 128 + k % 128] = buf0[(k / 128) * 128 + k % 128] ^ 32'hA5A55A5A;
    wslot = 10; req_lba = 100;
    pulse(2);
    @(posedge clk); wr_cnt <= 3;
    while (nwr < 2) @(posedge clk);
    @(posedge clk); wr_cnt <= wr_cnt + 5;
    while (nwr < 8 && nbad == 0) @(posedge clk);
    pulse(3); wait_ready;
    for (k = 0; k < 8 * 512; k = k + 1)
        if (card.mem[100 * 512 + k] !== (pat(10 * 512 + k) ^ ((k % 4 == 0 || k % 4 == 1) ? 8'h5A : 8'hA5))) begin
            if (errors < 10) $display("FAIL: card byte %0d after write = %02h", 100 * 512 + k, card.mem[100 * 512 + k]);
            errors = errors + 1;
        end
    $display("wrote 8 blocks, retries %0d, at %0t", stat_retries, $time);
    // ---- read them back into slots 20..22
    rslot = 20; req_lba = 100; rd_limit = 108; w = nrd;
    pulse(1);
    while (nrd < w + 8) @(posedge clk);
    pulse(3); wait_ready;
    check_slots(20, 100, 8);
    if (nbad) begin $display("FAIL: %0d blocks failed", nbad); errors = errors + 1; end
    $display("%0s: half %0d, %0d read, %0d written, %0d retries, %0d errors, at %0t", errors ? "FAIL" : "PASS",
             run_half, nrd, nwr, stat_retries, errors, $time);
    $finish;
`endif
end
initial begin #400_000_000; $display("FAIL: timeout"); $finish; end
endmodule
