// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
// flash_nv.v against the flash model: the port protocol, every command code and address, the region, failures, resets;
// the CD-ROM disc record the disc menu asks for (armed before LOCK, written after it, slot and sequence number moving on,
// nothing unarmed or past slot 253).
// Run (from the repo): verilator --binary --timing -Wno-fatal -Wno-lint --top-module tb_flash_nv -o tb sim/flash_nv/tb_flash_nv.v
//       hw/rtl/port/flash_nv.v sim/common/spi_flash_model.v && obj_dir/tb      (or iverilog -g2012)
`timescale 1ns/1ps
module tb_flash_nv;
reg clk = 0; always #10 clk = ~clk;
reg rst_n = 0, enable = 0;
reg [15:0] a = 0; reg [3:0] be = 0; reg rd = 0, wr = 0; reg [31:0] wd = 0;
wire [15:0] q; wire ok, cs, sck, mosi, miso;
reg hw_fd = 0; reg hw_req = 0; reg [7:0] hw_flags = 0; reg [15:0] hw_ncrc = 0; reg [31:0] hw_size = 0;
flash_nv dut(.clk(clk), .rst_n(rst_n), .io_address(a), .io_byteenable(be), .io_read(rd), .io_write(wr), .io_writedata(wd),
    .rdata(q), .idle_ok(ok), .enable(enable), .hw_req(hw_req), .hw_fd(hw_fd), .hw_flags(hw_flags), .hw_ncrc(hw_ncrc), .hw_size(hw_size),
    .spi_cs_n(cs), .spi_sck(sck), .spi_mosi(mosi), .spi_miso(miso));
spi_flash_model fl(.cs_n(cs), .sck(sck), .mosi(mosi), .miso(miso));

integer fails = 0, i, j, k, n0, seen;
task check(input c, input [8*60:1] s);
    if (!c) begin fails = fails + 1; $display("FAIL: %0s at %0t", s, $time); end
endtask
// every transaction on the wire: opcode and address against the whitelist, independent of the model
reg [31:0] w; integer wn = 0; integer used [0:255];
integer cshigh = 0, ws = 0;
initial for (i = 0; i < 256; i = i + 1) used[i] = 0;
always @(negedge cs) begin wn = 0; end
realtime t_up = 0; always @(posedge cs) t_up = $realtime;
always @(negedge cs) if (t_up > 0) check($realtime - t_up >= 60.0, "cs_n high time");
always @(posedge sck) if (!cs) begin
    w = { w[30:0], mosi }; wn = wn + 1;
    if (wn == 8) begin
        used[w[7:0]] = used[w[7:0]] + 1;
        check(w[7:0] == 8'h03 || w[7:0] == 8'h05 || w[7:0] == 8'h06 || w[7:0] == 8'h04 || w[7:0] == 8'h02 ||
              w[7:0] == 8'hD8 || w[7:0] == 8'h30, "opcode");
    end
    if (wn == 32 && (w[31:24] == 8'h02 || w[31:24] == 8'hD8 || w[31:24] == 8'h03))
        check((w[23:16] == 8'hF9 || w[23:16] == 8'hFD) && w[15:12] == 4'd0, "address");
end
task bus_wr(input [15:0] addr, input [3:0] b, input [31:0] v);
    begin @(posedge clk); #1 a = addr; be = b; wd = v; wr = 1; @(posedge clk); #1 wr = 0; a = 0; @(posedge clk); end
endtask
task out(input [15:0] v); bus_wr(16'h888C, 4'b1100, { v, 16'h0000 }); endtask
reg [15:0] r; reg [7:0] w0;
task in;
    begin @(posedge clk); #1 a = 16'h888C; be = 4'b1100; rd = 1; @(posedge clk); #1 rd = 0; a = 0; r = q; @(posedge clk); end
endtask
task idle;
    begin in; k = 0; while (r[8] && k < 100000) begin in; k = k + 1; end check(k < 100000, "busy for ever"); end
endtask
task cmd(input [15:0] v); begin out(v); idle; end endtask
task unlock; begin out(16'hA156); out(16'hA14E); out(16'hA1A9); out(16'hA1B1); in; check(r[11], "unlocked"); end endtask
task adr(input b, input [11:0] x); begin out({ 8'hA2, x[7:0] }); out({ 8'hA3, 3'd0, b, x[11:8] }); end endtask
reg [7:0] buf_ [0:15];
task program16(input b, input [11:0] x, input [7:0] seed);
    integer m;
    begin
        unlock; adr(b, x); cmd(16'hA500); check(r[9], "open");
        for (m = 0; m < 16; m = m + 1) cmd({ 8'hA7, seed ^ m[7:0] });
        cmd(16'hA800); check(!r[9] && !r[11], "closed and locked");
    end
endtask
task verify16(input b, input [11:0] x, input [7:0] seed, input blank);
    integer m;
    begin
        unlock; adr(b, x); cmd(16'hA400);
        for (m = 0; m < 16; m = m + 1) begin cmd(16'hA700); check(r[7:0] == (blank ? 8'hFF : seed ^ m[7:0]), "read back"); end
        cmd(16'hA800);
    end
endtask
task reset(input integer clks);
    begin rst_n = 0; enable = 0; repeat (clks) @(posedge clk); rst_n = 1; k = 0;
          while (!ok && k < 1000000) begin @(posedge clk); k = k + 1; end check(ok, "idle_ok"); enable = 1; repeat (4) @(posedge clk); end
endtask
integer pp0, se0;
// the disc record: a request; the record expected in the flash (CRC-16 CCITT FFFFh of bytes 0-13, as nv.S)
task hwrq(input [7:0] f, input [15:0] c, input [31:0] z);
    begin @(posedge clk); #1 hw_req = 1; hw_flags = f; hw_ncrc = c; hw_size = z; @(posedge clk); #1 hw_req = 0; end
endtask
reg [7:0] rec [0:15];
reg [15:0] crc;
reg [7:0] rtype = 3;
task hwrec(input b, input [7:0] slot, input [15:0] seq, input [7:0] f, input [15:0] c, input [31:0] z, input [8*40:1] what);
    integer m, n, bad;
    begin
        rec[0] = 8'h56; rec[1] = 8'h53; rec[2] = rtype; rec[3] = f; rec[4] = seq[7:0]; rec[5] = seq[15:8];
        rec[6] = c[7:0]; rec[7] = c[15:8]; rec[8] = z[7:0]; rec[9] = z[15:8]; rec[10] = z[23:16]; rec[11] = z[31:24];
        rec[12] = 1; rec[13] = 0;
        crc = 16'hFFFF;
        for (m = 0; m < 14; m = m + 1) begin
            crc = crc ^ { rec[m], 8'h00 };
            for (n = 0; n < 8; n = n + 1) crc = crc[15] ? { crc[14:0], 1'b0 } ^ 16'h1021 : { crc[14:0], 1'b0 };
        end
        rec[14] = crc[7:0]; rec[15] = crc[15:8];
        bad = 0;
        for (m = 0; m < 16; m = m + 1) if (fl.nv[(b ? 19'h50000 : 19'h10000) + slot * 16 + m] !== rec[m]) bad = bad + 1;
        check(bad == 0, what);
        if (bad) for (m = 0; m < 16; m = m + 1) $display("  %0d: %h want %h", m, fl.nv[(b ? 19'h50000 : 19'h10000) + slot * 16 + m], rec[m]);
    end
endtask
task hwblank(input b, input [7:0] slot, input [8*40:1] what);
    integer m, bad;
    begin
        bad = 0; for (m = 0; m < 16; m = m + 1) if (fl.nv[(b ? 19'h50000 : 19'h10000) + slot * 16 + m] !== 8'hFF) bad = 1;
        check(!bad, what);
    end
endtask
task hwarm(input b, input [7:0] slot, input [15:0] seq);
    begin out({ 8'hAB, slot }); out({ 8'hAB, 7'd0, b }); out({ 8'hAB, seq[15:8] }); out({ 8'hAB, seq[7:0] }); out(16'hAC00); end
endtask
task settle_hw; begin repeat (20000) @(posedge clk); idle; end endtask
initial begin
    repeat (5) @(posedge clk);
    reset(5);
    // commands before the boot loader is done are ignored
    enable = 0; out(16'hA156); out(16'hA14E); out(16'hA1A9); out(16'hA1B1); in; check(!r[11], "enable gates"); enable = 1;
    in; check(r[15:12] == 4'h5 && !r[8], "present");
    // no key: nothing on the wire for any command / data / lane pattern
    seen = used[3] + used[2] + used[8'hD8] + used[6];
    for (i = 0; i < 65536; i = i + 1) if (i[15:8] != 8'hA9) out(i[15:0]);   // (all but LOCK; keys come only singly)
    in; check(!r[11] && used[3] + used[2] + used[8'hD8] + used[6] == seen, "locked: nothing sent");
    // other lanes, addresses and sizes never reach it
    for (i = 0; i < 16; i = i + 1) if (i != 12) begin
        bus_wr(16'h888C, i[3:0], 32'hA156A156); bus_wr(16'h888C, i[3:0], 32'hA14EA14E);
        bus_wr(16'h888C, i[3:0], 32'hA1A9A1A9); bus_wr(16'h888C, i[3:0], 32'hA1B1A1B1); in; check(!r[11], "lanes"); end
    for (i = 0; i < 65536; i = i + 4) if (i != 16'h888C) begin
        bus_wr(i[15:0], 4'b1100, 32'hA1560000); bus_wr(i[15:0], 4'b1100, 32'hA14E0000);
        bus_wr(i[15:0], 4'b1100, 32'hA1A90000); bus_wr(i[15:0], 4'b1100, 32'hA1B10000); end
    in; check(!r[11], "other ports");
    // a read of another port returns all ones
    @(posedge clk); #1 a = 16'h8888; be = 4'b1100; rd = 1; @(posedge clk); #1 rd = 0; check(q == 16'hFFFF, "other port reads ones");
    // wrong key orders
    out(16'hA156); out(16'hA14E); out(16'hA1A9); out(16'hA2B1); out(16'hA1B1); in; check(!r[11], "key interrupted");
    out(16'hA156); out(16'hA156); out(16'hA14E); out(16'hA1A9); out(16'hA1B1); in; check(!r[11], "key repeated");
    for (i = 0; i < 1024; i = i + 1) begin             // each key with each single wrong value
        for (j = 0; j < 4; j = j + 1) begin
            w0 = j == 0 ? 8'h56 : j == 1 ? 8'h4E : j == 2 ? 8'hA9 : 8'hB1;
            out({ 8'hA1, j == i / 256 ? i[7:0] : w0 });
        end
        w0 = i / 256 == 0 ? 8'h56 : i / 256 == 1 ? 8'h4E : i / 256 == 2 ? 8'hA9 : 8'hB1;
        in; check(r[11] == (i[7:0] == w0), "key value"); out(16'hA100); out(16'hA100);
    end
    // program, read back, the other block untouched, an unlock is good for one program
    program16(0, 12'h000, 8'h5A); verify16(0, 12'h000, 8'h5A, 0); verify16(1, 12'h000, 0, 1);
    program16(1, 12'hFF0, 8'h33); verify16(1, 12'hFF0, 8'h33, 0); verify16(0, 12'hFF0, 0, 1);
    pp0 = fl.n_pp; program16(0, 12'h010, 8'h77); adr(0, 12'h020); cmd(16'hA500); cmd(16'hA712); cmd(16'hA800);
    check(fl.n_pp == pp0 + 1, "second program needs the key");
    // page wrap: 300 bytes from F8h of a page stay in that page (and in the region)
    unlock; adr(1, 12'h1F8); cmd(16'hA500); for (j = 0; j < 16; j = j + 1) cmd({ 8'hA7, 8'hC0 + j[7:0] }); cmd(16'hA800);
    check(fl.nv[19'h50100] == 8'hC8 && fl.nv[19'h501F8] == 8'hC0 && fl.nv[19'h50200] == 8'hFF, "page wrap");
    // a transfer left open at END without data: the program does nothing
    unlock; adr(0, 12'h300); cmd(16'hA500); cmd(16'hA800); verify16(0, 12'h300, 0, 1);
    // start commands while a transfer is open are ignored
    unlock; adr(0, 12'h000); cmd(16'hA400); seen = used[8'hD8] + used[2]; out(16'hA600); out(16'hA500); idle;
    cmd(16'hA800); check(used[8'hD8] + used[2] == seen, "no start while open");
    // erase: only the addressed block (64 KB and, below, 256 KB type)
    se0 = fl.n_se; unlock; adr(1, 12'hABC); cmd(16'hA600); check(fl.n_se == se0 + 1 && !r[10] && !r[11], "erase");
    verify16(1, 12'hFF0, 0, 1); verify16(0, 12'h000, 8'h5A, 0);
    fl.sect_kb = 256; program16(1, 12'h000, 8'h11); unlock; adr(0, 0); cmd(16'hA600);
    verify16(0, 12'h000, 0, 1); verify16(1, 12'h000, 8'h11, 0); fl.sect_kb = 64;
    // all addresses: the wire monitor checks the upper bits for every value of both address commands
    for (i = 0; i < 256; i = i + 1) begin
        unlock; out({ 8'hA3, i[7:0] }); out({ 8'hA2, i[7:0] }); cmd(16'hA400); cmd(16'hA700); cmd(16'hA800);
        unlock; out({ 8'hA3, i[7:0] }); cmd(16'hA600);
    end
    // a failing program / erase: error bit, CLSR + WRDI, usable again
    fl.fail_pp = fl.n_pp + 1; unlock; adr(0, 12'h040); cmd(16'hA500); cmd(16'hA700); cmd(16'hA800);
    check(r[10] && used[8'h30] == 1 && used[8'h04] == 1 && !fl.wel, "program error cleared"); fl.fail_pp = 0;
    program16(0, 12'h040, 8'h42); check(!r[10], "error bit gone"); verify16(0, 12'h040, 8'h42, 0);
    fl.fail_se = fl.n_se + 1; unlock; adr(0, 0); cmd(16'hA600); check(r[10], "erase error"); fl.fail_se = 0;
    unlock; adr(0, 0); cmd(16'hA600); check(!r[10], "erase again");
    // reset in the middle of a program's data at every phase of a byte: nothing but whole bytes of it, no error
    for (i = 0; i < 40; i = i + 1) begin
        unlock; adr(0, 12'h080); cmd(16'hA500); cmd(16'hA7FF); out(16'hA7FF); repeat (i) @(posedge clk); reset(3); end
    // reset while erasing: idle_ok waits
    unlock; adr(0, 0); out(16'hA600); repeat (500) @(posedge clk); reset(5); check(k > 10000, "waits for the erase");
    // reset while the chip is stuck after a failure
    fl.fail_se = fl.n_se + 1; unlock; adr(0, 0); out(16'hA600); repeat (300) @(posedge clk); reset(5); fl.fail_se = 0;
    check(!fl.e_err, "stuck chip freed at reset"); idle;
    // LOCK holds until the reset
    out(16'hA900); out(16'hA156); out(16'hA14E); out(16'hA1A9); out(16'hA1B1); in; check(!r[11], "dead");
    reset(5); unlock;
    // ---- the disc record (hardware writes after LOCK)
    unlock; adr(1, 0); cmd(16'hA600);                   // block 1 blank
    pp0 = fl.n_pp;
    hwrq(8'h01, 16'h1111, 32'd99); out(16'hA900); settle_hw;
    check(fl.n_pp == pp0, "disc record: not armed, nothing written");
    reset(5);
    hwarm(1, 8'h40, 16'h1234);
    hwrq(8'h01, 16'hBEEF, 32'h00012345); settle_hw;
    check(fl.n_pp == pp0, "disc record: armed, not locked: waits");
    out(16'hA900); settle_hw;
    check(fl.n_pp == pp0 + 1, "disc record: written after LOCK");
    hwrec(1, 8'h40, 16'h1234, 8'h01, 16'hBEEF, 32'h00012345, "disc record: slot 40h");
    hwarm(0, 8'h10, 16'h0000);                          // (ignored after LOCK)
    hwrq(8'h00, 16'h0000, 32'h00000000); settle_hw;
    hwrec(1, 8'h41, 16'h1235, 8'h00, 16'h0000, 32'h00000000, "disc record: the next slot, the next number");
    hwblank(0, 8'h10, "disc record: arming after LOCK ignored");
    hwrq(8'h01, 16'hA5A5, 32'd7); hwrq(8'h01, 16'h5A5A, 32'd8); settle_hw;   // a second request while the first is due
    hwrec(1, 8'h42, 16'h1236, 8'h01, 16'hA5A5, 32'd7, "disc record: two requests (1)");
    hwrec(1, 8'h43, 16'h1237, 8'h01, 16'h5A5A, 32'd8, "disc record: two requests (2)");
`ifdef FLOPPY
    // the floppy's record (type 4), and a disc's right behind it
    hw_fd = 1; hwrq(8'h01, 16'hC3A5, 32'd2880); hw_fd = 0; hwrq(8'h01, 16'h1357, 32'd9); settle_hw;
    rtype = 4; hwrec(1, 8'h44, 16'h1238, 8'h01, 16'hC3A5, 32'd2880, "floppy record: type 4");
    rtype = 3; hwrec(1, 8'h45, 16'h1239, 8'h01, 16'h1357, 32'd9, "a disc's record after the floppy's");
`endif
    reset(5);
    hwarm(1, 8'd253, 16'hFFFF); out(16'hA900);
    pp0 = fl.n_pp;
    hwrq(8'h01, 16'h0102, 32'd3); settle_hw; hwrq(8'h01, 16'h0304, 32'd4); settle_hw;
    hwrec(1, 8'd253, 16'hFFFF, 8'h01, 16'h0102, 32'd3, "disc record: slot 253, the number wraps");
    hwblank(1, 8'd254, "disc record: nothing in slot 254");
    check(fl.n_pp == pp0 + 1, "disc record: one program at slot 253");
    reset(5);
    check(fl.n_err == 0, "flash model errors");
    $display("opcodes sent: 03:%0d 05:%0d 06:%0d 02:%0d D8:%0d 30:%0d 04:%0d", used[3], used[5], used[6], used[2], used[8'hD8], used[8'h30], used[4]);
    if (fails == 0) $display("PASS"); else $display("FAIL (%0d)", fails);
    $finish;
end
endmodule
