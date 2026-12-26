// The CD-ROM disc menu's logic (hw/rtl/port/cd_menu.v) against a model of the drive's disc table (one clock of read
// latency) and the character buffer it writes. 12 discs (slot 12 empty, slot 13 named: not a disc), "Delta", "Kilo"
// and "Lima" too fragmented; "Charlie" in the drive. Checks the screen (title, lines, the ► of the disc in the drive,
// the selected line inverted, grey lines, the scroll arrows, the help line), Up / Down / PgUp / PgDn / Home / End
// skipping grey entries (and End / PgDn falling back upwards), letters (case ignored; a grey disc is no match), Esc and
// Scroll Lock (close, nothing else), Enter (eject + load of the disc, the settings record with its name's CRC-16 and
// size; "(no disc)"; the disc already in the drive: loaded again, no record), and the drive off (only "(no disc)",
// Enter changes nothing). Long names (the table's 64-character names): a 55-character name shown in full, a
// 64-character one, and one cut at 64 with the "longer" flag ("..." in its last three columns); the record's CRC is
// still of the first 32 bytes.
// Prints "FAIL ..." lines and "tb_cd_menu: PASS" or "tb_cd_menu: FAIL (n)".
`timescale 1ns/1ps
module tb;
reg clk = 0, rst_n = 0;
always #5 clk = ~clk;

reg         open = 0, kev = 0, drv_ok = 1, m_present = 1;
reg  [8:0]  kcode = 0;
reg  [7:0]  m_idx = 2;
wire        close, ld_req, ld_none, nv_req, show, cb_we;
wire [7:0]  ld_idx, nv_flags;
wire [15:0] nv_ncrc;
wire [31:0] nv_size;
wire [12:0] t_a;
reg         f_ok = 0, f_present = 0;                        // (FLOPPY) the floppy drive: the table's second half
reg  [7:0]  f_idx = 0;
wire        ld_fd;
reg         l_fd;
reg  [31:0] t_q;
wire [9:0]  cb_a;
wire [8:0]  cb_d;
cd_menu #(.CD_DISCS(32)) dut (.clk(clk), .rst_n(rst_n), .open(open), .close(close), .kev(kev), .kcode(kcode),
    .t_a(t_a), .t_q(t_q), .drv_ok(drv_ok), .m_present(m_present), .m_idx(m_idx),
    .f_ok(f_ok), .f_present(f_present), .f_idx(f_idx), .ld_fd(ld_fd),
    .ld_req(ld_req), .ld_none(ld_none), .ld_idx(ld_idx),
    .nv_req(nv_req), .nv_flags(nv_flags), .nv_ncrc(nv_ncrc), .nv_size(nv_size),
    .show(show), .cb_we(cb_we), .cb_a(cb_a), .cb_d(cb_d));

// ---------------------------------------------------------------- the drive's table, the character buffer
reg [31:0] tram [0:2047];
always @(posedge clk) t_q <= tram[t_a[10:0]];
reg [8:0] scr [0:863];
always @(posedge clk) if (cb_we) scr[cb_a] <= cb_d;
integer i, j, errors = 0;
task disc(input integer d, input [8*64:1] name, input [1:0] frag, input [31:0] size);
    begin
        for (j = 0; j < 64; j = j + 1) tram[d * 32 + j / 4][8 * (j % 4) +: 8] = name[8 * 64 - 8 * j -: 8];
        tram[d * 32 + 16] = (frag[0] ? 32'h01000000 : 32'd0) | (frag[1] ? 32'h02000000 : 32'd0) | (5 << 12) | d;   // (2: cut at 64)
        tram[d * 32 + 17] = size;
    end
endtask
// names left-aligned, the rest 0 (as the BIOS writes them)
function [8*64:1] nam(input [8*64:1] s);
    integer k, l;
    begin
        nam = 0; l = 0;
        for (k = 64; k >= 1; k = k - 1) if (s[8 * k -: 8] != 0) begin nam[8 * 64 - 8 * l -: 8] = s[8 * k -: 8]; l = l + 1; end
    end
endfunction

// the CRC-16 the BIOS takes of a name (CCITT, FFFFh, its first 32 bytes)
function [15:0] crc32b(input integer d);
    integer k, b;
    reg [15:0] c;
    reg [7:0] by;
    begin
        c = 16'hFFFF;
        for (k = 0; k < 32; k = k + 1) begin
            by = tram[d * 32 + k / 4][8 * (k % 4) +: 8];
            c = c ^ { by, 8'd0 };
            for (b = 0; b < 8; b = b + 1) c = c[15] ? { c[14:0], 1'b0 } ^ 16'h1021 : { c[14:0], 1'b0 };
        end
        crc32b = c;
    end
endfunction

// ---------------------------------------------------------------- events
integer n_close = 0, n_ld = 0, n_nv = 0;
reg       l_none; reg [7:0] l_idx, l_fl; reg [15:0] l_crc; reg [31:0] l_size;
always @(posedge clk) begin
    if (close) begin n_close = n_close + 1; open <= 1'b0; end      // (kbd_hotkey drops `open` the clock after)
    if (ld_req) begin n_ld = n_ld + 1; l_none = ld_none; l_idx = ld_idx; l_fd = ld_fd; end
    if (nv_req) begin n_nv = n_nv + 1; l_fl = nv_flags; l_crc = nv_ncrc; l_size = nv_size; end
end
task wait_idle; begin repeat (3000) @(posedge clk); end endtask
task key(input [8:0] k);
    begin @(negedge clk); kev = 1; kcode = k; @(negedge clk); kev = 0; wait_idle; end
endtask
task do_open; begin n_close = 0; n_ld = 0; n_nv = 0; @(negedge clk); open = 1; wait_idle; end endtask

// ---------------------------------------------------------------- the screen
function [8*72:1] row(input integer r);
    integer c;
    begin for (c = 0; c < 72; c = c + 1) row[8 * 72 - 8 * c -: 8] = { 1'b0, scr[r * 72 + c][6:0] }; end
endfunction
task expect_row(input integer r, input [8*72:1] want, input [8*40:1] what);
    if (row(r) != want) begin errors = errors + 1; $display("FAIL %0s: row %0d \"%0s\", want \"%0s\"", what, r, row(r), want); end
endtask
task expect_attr(input integer r, input integer c, input [1:0] a, input [8*40:1] what);
    if (scr[r * 72 + c][8:7] != a) begin
        errors = errors + 1; $display("FAIL %0s: row %0d column %0d attribute %0d, want %0d", what, r, c, scr[r * 72 + c][8:7], a);
    end
endtask
// the selected line: the row with attribute 1 in column 2 (-1 none)
function integer sel_row(input integer dummy);
    integer r;
    begin sel_row = -1; for (r = 2; r <= 9; r = r + 1) if (scr[r * 72 + 2][8:7] == 2'd1) sel_row = r; end
endfunction
task expect_sel(input integer r, input [8*64:1] name, input [8*40:1] what);
    reg [8*72:1] rw;
    begin
        rw = row(r);
        if (sel_row(0) != r || rw[8 * 69 -: 8 * 64] != { name }) begin
            errors = errors + 1; $display("FAIL %0s: selected row %0d (\"%0s\"), want %0d (%0s)", what, sel_row(0), rw, r, name);
        end
    end
endtask
task expect_n(input integer c, input integer l, input integer v, input [8*40:1] what);
    if (n_close != c || n_ld != l || n_nv != v) begin
        errors = errors + 1; $display("FAIL %0s: close %0d load %0d record %0d, want %0d %0d %0d", what, n_close, n_ld, n_nv, c, l, v);
    end
endtask

// a list line: column 1 the mark, 3-66 the name, 70 the arrow
function [8*72:1] line(input [7:0] mark, input [8*64:1] name, input [7:0] arrow);
    begin line = { " ", mark, " ", name, "   ", arrow, " " }; end
endfunction
function [8*64:1] pad16(input [8*64:1] s);
    integer k, l;
    begin
        pad16 = {64{" "}}; l = 0;
        for (k = 64; k >= 1; k = k - 1) if (s[8 * k -: 8] != 0) begin pad16[8 * 64 - 8 * l -: 8] = s[8 * k -: 8]; l = l + 1; end
    end
endfunction

initial begin
    for (i = 0; i < 2048; i = i + 1) tram[i] = 0;
    disc(0, nam("Alpha"), 0, 1000);    disc(1, nam("beta"), 0, 1001);     disc(2, nam("Charlie"), 0, 1002);
    disc(3, nam("Delta"), 1, 1003);    disc(4, nam("Echo"), 0, 333333);   disc(5, nam("Foxtrot"), 0, 1005);
    disc(6, nam("Golf"), 0, 1006);     disc(7, nam("Hotel"), 0, 1007);    disc(8, nam("India"), 0, 1008);
    disc(9, nam("Juliet"), 0, 1009);   disc(10, nam("Kilo"), 1, 1010);    disc(11, nam("Lima"), 1, 1011);
    disc(13, nam("Not a disc"), 0, 5);
    repeat (5) @(posedge clk); rst_n = 1; repeat (5) @(posedge clk);
    if (show !== 1'b0) begin errors = errors + 1; $display("FAIL shown before the hotkey"); end

    // ---- open: Charlie in the drive and selected, Delta grey, more below
    do_open;
    if (!show) begin errors = errors + 1; $display("FAIL not shown after opening"); end
`ifdef FLOPPY
    expect_row(0, { " CD-ROM     Floppy A:", {51{" "}} }, "title");
    expect_attr(0, 14, 2, "title: the floppy list not shown");
`else
    expect_row(0, { " CD-ROM", {65{" "}} }, "title");
`endif
    expect_attr(0, 1, 3, "title");
    expect_row(1, {72{" "}}, "row 1");
    expect_row(2, line(" ", pad16("(no disc)"), " "), "no disc");
    expect_row(3, line(" ", pad16("Alpha"), " "), "Alpha");
    expect_row(5, line(8'h10, pad16("Charlie"), " "), "Charlie in the drive");
    expect_row(9, line(" ", pad16("Golf"), 8'h19), "Golf, more below");
`ifdef FLOPPY
    expect_row(11, { " ", 8'h18, 8'h19, " select  ", 8'h1B, 8'h1A, " CD-ROM / floppy  Enter load  Esc close", {21{" "}} }, "help");
`else
    expect_row(11, { " ", 8'h18, 8'h19, " select  Enter load  Esc close", {39{" "}} }, "help");
`endif
    expect_sel(5, pad16("Charlie"), "open");
    expect_attr(6, 3, 2, "Delta grey"); expect_attr(6, 70, 0, "the arrow column"); expect_attr(4, 3, 0, "beta");
    expect_attr(5, 0, 1, "selected from column 0"); expect_attr(5, 69, 1, "selected to column 69");
    // ---- moves
    key(9'h172); expect_sel(7, pad16("Echo"), "Down skips Delta");
    key(9'h175); expect_sel(5, pad16("Charlie"), "Up skips Delta");
    key(9'h169); expect_sel(9, pad16("Juliet"), "End: Lima, Kilo grey");
    expect_row(2, line(8'h10, pad16("Charlie"), 8'h18), "End: scrolled, more above");
    expect_row(9, line(" ", pad16("Juliet"), 8'h19), "End: more below (grey)");
    key(9'h072); expect_sel(9, pad16("Juliet"), "Down at the last that can be chosen");
    key(9'h16C); expect_sel(2, pad16("(no disc)"), "Home");
    expect_row(2, line(" ", pad16("(no disc)"), " "), "Home: no arrow above");
    key(9'h17A); expect_sel(9, pad16("Hotel"), "PgDn");
    key(9'h17A); expect_sel(9, pad16("Juliet"), "PgDn: end, falls back");
    key(9'h17D); expect_sel(2, pad16("beta"), "PgUp");
    key(9'h075); expect_sel(2, pad16("Alpha"), "keypad 8");
    key(9'h175); key(9'h175); expect_sel(2, pad16("(no disc)"), "Up at the top");
    key(9'h034); expect_sel(9, pad16("Golf"), "letter g");
    key(9'h023); expect_sel(9, pad16("Golf"), "letter d: Delta grey, no match");
    key(9'h032); expect_sel(4, pad16("beta"), "letter b (lower-case name)");
    key(9'h01A); expect_sel(4, pad16("beta"), "letter z: none");
    key(9'h021); expect_sel(5, pad16("Charlie"), "letter c");
    expect_n(0, 0, 0, "no close yet");
    // ---- Esc: closed, nothing changed
    key(9'h076);
    expect_n(1, 0, 0, "Esc");
    if (show) begin errors = errors + 1; $display("FAIL shown after Esc"); end
    // ---- Scroll Lock closes too
    do_open; key(9'h07E); expect_n(1, 0, 0, "Scroll Lock");
    // ---- Enter on Echo: eject + load disc 4, the record
    do_open; expect_sel(5, pad16("Charlie"), "reopened: the drive's disc");
    key(9'h172); key(9'h15A);
    expect_n(1, 1, 1, "Enter Echo");
    if (l_none !== 1'b0 || l_idx !== 8'd4) begin errors = errors + 1; $display("FAIL Enter Echo: load none %b disc %0d", l_none, l_idx); end
    if (l_fl !== 8'd1 || l_crc !== crc32b(4) || l_size !== 32'd333333) begin
        errors = errors + 1; $display("FAIL Enter Echo: record flags %0d CRC %04x size %0d, want 1 %04x 333333", l_fl, l_crc, l_size, crc32b(4));
    end
    if (show) begin errors = errors + 1; $display("FAIL shown after Enter"); end
    // ---- Enter on the disc in the drive: loaded again, no record
    m_idx = 4;
    do_open; expect_sel(7, pad16("Echo"), "Echo in the drive");
    expect_row(7, line(8'h10, pad16("Echo"), " "), "Echo marked");
    key(9'h05A); expect_n(1, 1, 0, "Enter on the disc in the drive");
    // ---- "(no disc)"
    do_open; key(9'h16C); key(9'h05A);
    expect_n(1, 1, 1, "Enter no disc");
    if (l_none !== 1'b1 || l_fl !== 8'd0) begin errors = errors + 1; $display("FAIL Enter no disc: none %b flags %0d", l_none, l_fl); end
    // ---- no disc in the drive: "(no disc)" marked and selected
    m_present = 0;
    do_open; expect_sel(2, pad16("(no disc)"), "empty drive");
    expect_row(2, line(8'h10, pad16("(no disc)"), " "), "empty drive marked");
    key(9'h05A); expect_n(1, 1, 0, "Enter no disc, already empty");
    // ---- the drive off: "(no disc)" alone, Enter changes nothing
    drv_ok = 0; m_present = 1;
    do_open;
    expect_row(3, {72{" "}}, "drive off: no list");
    expect_row(9, {72{" "}}, "drive off: no list (9)");
    key(9'h172); expect_sel(2, pad16("(no disc)"), "drive off: Down");
    key(9'h05A); expect_n(1, 0, 0, "drive off: Enter");

    // ---- long names: 55 characters in full, 64 in full, 64 + the "longer" flag: "..." in columns 64-66
    drv_ok = 1; m_present = 1; m_idx = 1;
    for (i = 0; i < 2048; i = i + 1) tram[i] = 0;
    disc(0, nam("Alpha"), 0, 2000);
    disc(1, nam("Microsoft Windows 2000 Professional SP4 OEM [X05-07175]"), 0, 2001);
    disc(2, nam("The Elder Scrolls Chapter Two - Daggerfall (1996) Collector's Ed"), 0, 2002);
    disc(3, nam("The Elder Scrolls Chapter Two - Daggerfall (1996) Collector's Ed"), 2, 2003);
    do_open;
    expect_sel(4, pad16("Microsoft Windows 2000 Professional SP4 OEM [X05-07175]"), "55 characters, selected");
    expect_row(4, line(8'h10, pad16("Microsoft Windows 2000 Professional SP4 OEM [X05-07175]"), " "), "55 characters in full");
    expect_row(5, line(" ", "The Elder Scrolls Chapter Two - Daggerfall (1996) Collector's Ed", " "), "64 characters in full");
    expect_row(6, line(" ", "The Elder Scrolls Chapter Two - Daggerfall (1996) Collector's...", " "), "cut at 64: ...");
    expect_attr(6, 66, 0, "cut at 64: ... in the line's colour");
    key(9'h172); key(9'h172); expect_sel(6, "The Elder Scrolls Chapter Two - Daggerfall (1996) Collector's...", "Down to the cut name");
    key(9'h05A);
    expect_n(1, 1, 1, "Enter on the cut name");
    if (l_idx !== 8'd3 || l_crc !== crc32b(3) || l_size !== 32'd2003) begin
        errors = errors + 1; $display("FAIL Enter on the cut name: disc %0d CRC %04x size %0d, want 3 %04x 2003", l_idx, l_crc, l_size, crc32b(3));
    end

`ifdef FLOPPY
    // ---- the floppy list: Right / Left / Tab, its own drive, slots and record; the CD's list as it was
    for (i = 0; i < 2048; i = i + 1) tram[i] = 0;
    disc(0, nam("Alpha"), 0, 2000); disc(1, nam("Bravo"), 0, 2001);
    disc(32, nam("Boot disk"), 0, 2880); disc(33, nam("Odd size"), 1, 721); disc(34, nam("Setup 1"), 0, 3360); disc(35, nam("Setup 2"), 0, 3360);
    m_idx = 1; f_ok = 1; f_present = 1; f_idx = 2;
    do_open; expect_sel(4, pad16("Bravo"), "the CD's list first");
    key(9'h174);
    expect_sel(5, pad16("Setup 1"), "Right: the floppy list, its disk");
    expect_attr(0, 1, 2, "title: the CD's list not shown"); expect_attr(0, 14, 3, "title: the floppy list");
    expect_row(2, line(" ", pad16("(no disk)"), " "), "no disk");
    expect_row(5, line(8'h10, pad16("Setup 1"), " "), "Setup 1 in the drive");
    expect_attr(4, 3, 2, "Odd size grey"); expect_row(7, {72{" "}}, "four images");
    key(9'h175); expect_sel(3, pad16("Boot disk"), "Up skips the grey one");
    key(9'h16B); expect_sel(4, pad16("Bravo"), "Left: the CD's list");
    key(9'h00D); expect_sel(5, pad16("Setup 1"), "Tab: the floppy list");
    key(9'h172); key(9'h15A);
    expect_n(1, 1, 1, "Enter Setup 2");
    if (l_fd !== 1'b1 || l_none !== 1'b0 || l_idx !== 8'd3 || l_fl !== 8'd1 || l_crc !== crc32b(35)) begin
        errors = errors + 1; $display("FAIL Enter Setup 2: floppy %b none %b disk %0d flags %0d CRC %04x", l_fd, l_none, l_idx, l_fl, l_crc);
    end
    f_idx = 3; do_open; expect_sel(6, pad16("Setup 2"), "opened again: the floppy list"); key(9'h16C); key(9'h05A);
    expect_n(1, 1, 1, "Enter no disk");
    if (l_fd !== 1'b1 || l_none !== 1'b1 || l_fl !== 8'd0) begin errors = errors + 1; $display("FAIL Enter no disk: %b %b %0d", l_fd, l_none, l_fl); end
    f_present = 0; drv_ok = 0;                                  // (the CD-ROM drive off: the floppy's list is still there)
    do_open; expect_sel(2, pad16("(no disk)"), "no disk in"); expect_row(3, line(" ", pad16("Boot disk"), " "), "the CD-ROM drive off");
    key(9'h16B); expect_row(3, {72{" "}}, "Left: the CD-ROM drive off"); drv_ok = 1; key(9'h076);
    do_open; key(9'h175); key(9'h15A);
    if (l_fd !== 1'b0 || l_idx !== 8'd0 || l_crc !== crc32b(0)) begin errors = errors + 1; $display("FAIL the CD's list: floppy %b disc %0d", l_fd, l_idx); end
    f_ok = 0; do_open; key(9'h174); expect_row(3, {72{" "}}, "no floppy drive: no list"); key(9'h05A); expect_n(1, 0, 0, "no floppy drive: Enter");
`endif
    if (errors == 0) $display("tb_cd_menu: PASS"); else $display("tb_cd_menu: FAIL (%0d)", errors);
    $finish;
end
initial begin #50000000; $display("tb_cd_menu: FAIL (timeout)"); $finish; end
endmodule
