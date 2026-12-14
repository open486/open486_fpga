// The CD-ROM menu overlay (hw/rtl/port/osd_overlay.v + osd_font.v) on the two video paths' timings at once, as in
// pc_soc: a 640x400 VGA text-mode frame on a 25 MHz pixel clock and an 800x600 SVGA frame on 40 MHz, sharing the font
// ROM; and a third overlay on a 720x400 frame (9-dot text, 28 MHz; a font of its own); the character buffer written on the system clock. The input picture is a pattern of each pixel's position.
// Every output pixel of the frames from the third on is checked (a frame in which the menu opens or closes is not)
// against a model written here: outside the
// box (and with the menu off) the input pixel, inside it the 1-pixel white border, the blue padding, the 72 x 12 cells
// (glyph bits from the font, white / blue, inverted, grey, yellow) - the box centred in the measured picture; and sync /
// blank / colour all delayed by the same LAT clocks.
// Prints "FAIL ..." lines (the first few per path) and "tb_osd_overlay: PASS" or "tb_osd_overlay: FAIL (n)".
`timescale 1ns/1ps
module vgen #(parameter integer HA = 640, HB = 160, VA = 400, VB = 49, HS0 = 16, HSL = 96, VS0 = 12, VSL = 2) (
    input clk, output reg hs, output reg vs, output reg blank_n, output reg [7:0] r, output reg [7:0] g, output reg [7:0] b,
    output reg [31:0] frame
);
integer x = 0, y = 0;
initial frame = 0;
always @(posedge clk) begin
    blank_n <= x < HA && y < VA;
    hs <= x >= HA + HS0 && x < HA + HS0 + HSL;
    vs <= y >= VA + VS0 && y < VA + VS0 + VSL;
    r <= x; g <= y; b <= { x[9:8], y[9:8], 4'h3 };
    if (x == HA + HB - 1) begin
        x <= 0;
        if (y == VA + VB - 1) begin y <= 0; frame <= frame + 1; end else y <= y + 1;
    end else x <= x + 1;
end
endmodule

module ocheck #(parameter integer LAT = 5, parameter NAME = "path", parameter integer FONT = 0) (
    input clk_px, input show,
    input hs_i, input vs_i, input blank_n_i, input [7:0] r_i, input [7:0] g_i, input [7:0] b_i,
    input hs_o, input vs_o, input blank_n_o, input [7:0] r_o, input [7:0] g_o, input [7:0] b_o
);
// the input LAT clocks ago
reg [26:0] hist [0:15];
integer i, x = 0, y = 0, gap = 0, wid = 0, hgt = 0, errors = 0, frames = 0, shown = 0, plain = 0, ferr = 0, fpix = 0;
reg fshow = 0, fsteady = 0;
reg [26:0] old;
reg [23:0] want;
integer bx, by, tx, ty, cix, code, at, bt;
always @(posedge clk_px) begin
    for (i = 15; i > 0; i = i - 1) hist[i] <= hist[i - 1];
    hist[0] <= { hs_i, vs_i, blank_n_i, r_i, g_i, b_i };
    old = hist[LAT];                    // (the output before this edge: the input sampled LAT + 1 edges ago)
    if (show !== fshow) fsteady = 0;
    if (frames >= 2) begin
        if ({ hs_o, vs_o, blank_n_o } !== old[26:24]) begin
            ferr = ferr + 1; if (errors + ferr < 5) $display("FAIL %0s: sync / blank not delayed by %0d", NAME, LAT);
        end
        if (blank_n_o) begin
            want = old[23:0];
            bx = (wid - 586) / 2; by = (hgt - 202) / 2;
            if (fshow && x >= bx && x < bx + 586 && y >= by && y < by + 202) begin
                tx = x - bx - 5; ty = y - by - 5;
                if (x == bx || x == bx + 585 || y == by || y == by + 201) want = 24'hFFFFFF;
                else if (tx >= 0 && tx < 576 && ty >= 0 && ty < 192) begin
                    cix = (ty / 16) * 72 + tx / 8;
                    code = tb.cells[cix] & 8'h7F; at = tb.cells[cix] >> 7;
                    bt = FONT ? tb.font_c.rom[code * 16 + ty % 16][7 - tx % 8] : tb.font.rom[code * 16 + ty % 16][7 - tx % 8];
                    want = !bt ? (at == 1 ? 24'hFFFFFF : 24'h0000AA) :
                           at == 0 ? 24'hFFFFFF : at == 1 ? 24'h0000AA : at == 2 ? 24'h808080 : 24'hFFFF55;
                end else want = 24'h0000AA;
            end
            fpix = fpix + 1;
            if ({ r_o, g_o, b_o } !== want) begin
                ferr = ferr + 1;
                if (fsteady && errors + ferr < 6)
                    $display("FAIL %0s: frame %0d pixel (%0d, %0d) %06x, want %06x", NAME, frames, x, y, { r_o, g_o, b_o }, want);
            end
        end
    end
    // the output's position and the picture's size; a frame counts if `show` did not change during it
    if (blank_n_o) begin x = x + 1; gap = 0; end
    else begin
        if (x != 0) begin wid = x; y = y + 1; end
        x = 0; gap = gap + 1;
        if (gap == 1024) begin
            if (frames >= 2 && fsteady) begin
                errors = errors + ferr;
                if (fpix != wid * hgt) begin errors = errors + 1; $display("FAIL %0s: %0d pixels in a frame", NAME, fpix); end
                if (fshow) shown = shown + 1; else plain = plain + 1;
            end
            hgt = y; y = 0; frames = frames + 1; ferr = 0; fpix = 0; fshow = show; fsteady = 1;
        end
    end
end
endmodule

module tb;
reg clk = 0, c25 = 0, c40 = 0, c28 = 0;
always #6 clk = ~clk;                   // ~85 MHz
always #20 c25 = ~c25;
always #12.5 c40 = ~c40;
always #17.7 c28 = ~c28;
reg rst25 = 0, rst40 = 0;

// ---- the character buffer contents (the model's copy) and the writes
reg [8:0] cells [0:863];
reg       cb_we = 0;
reg       show = 0;
reg [9:0] cb_a = 0;
reg [8:0] cb_d = 0;
integer   i;
task wcell(input integer a, input [8:0] d);
    begin @(negedge clk); cb_we = 1; cb_a = a; cb_d = d; cells[a] = d; @(negedge clk); cb_we = 0; end
endtask

// ---- the two paths
wire hs_a, vs_a, bl_a, hs_b, vs_b, bl_b, hso_a, vso_a, blo_a, hso_b, vso_b, blo_b;
wire [7:0] r_a, g_a, b_a, r_b, g_b, b_b, ro_a, go_a, bo_a, ro_b, go_b, bo_b, fq_a, fq_b;
wire [10:0] fa_a, fa_b, fa_c;
wire [31:0] fr_a, fr_b, fr_c;
wire hs_c, vs_c, bl_c, hso_c, vso_c, blo_c;
wire [7:0] r_c, g_c, b_c, ro_c, go_c, bo_c, fq_c;
vgen #(.HA(640), .HB(160), .VA(400), .VB(49)) ga (.clk(c25), .hs(hs_a), .vs(vs_a), .blank_n(bl_a), .r(r_a), .g(g_a), .b(b_a), .frame(fr_a));
vgen #(.HA(800), .HB(256), .VA(600), .VB(28), .HS0(40), .HSL(128), .VS0(1), .VSL(4)) gb (.clk(c40), .hs(hs_b), .vs(vs_b), .blank_n(bl_b), .r(r_b), .g(g_b), .b(b_b), .frame(fr_b));
vgen #(.HA(720), .HB(180), .VA(400), .VB(49), .HS0(18), .HSL(108)) gc (.clk(c28), .hs(hs_c), .vs(vs_c), .blank_n(bl_c), .r(r_c), .g(g_c), .b(b_c), .frame(fr_c));
osd_font font (.clk_a(c25), .a_a(fa_a), .q_a(fq_a), .clk_b(c40), .a_b(fa_b), .q_b(fq_b));
osd_font font_c (.clk_a(c28), .a_a(fa_c), .q_a(fq_c), .clk_b(c28), .a_b(11'd0), .q_b());
osd_overlay oc (.clk(clk), .cb_we(cb_we), .cb_a(cb_a), .cb_d(cb_d), .show(show), .clk_px(c28), .rst_px_n(rst40),
    .hs_i(hs_c), .vs_i(vs_c), .blank_n_i(bl_c), .r_i(r_c), .g_i(g_c), .b_i(b_c),
    .hs_o(hso_c), .vs_o(vso_c), .blank_n_o(blo_c), .r_o(ro_c), .g_o(go_c), .b_o(bo_c), .f_a(fa_c), .f_q(fq_c));
ocheck #(.NAME("VGA 720"), .FONT(1)) cc (.clk_px(c28), .show(show), .hs_i(hs_c), .vs_i(vs_c), .blank_n_i(bl_c),
    .r_i(r_c), .g_i(g_c), .b_i(b_c), .hs_o(hso_c), .vs_o(vso_c), .blank_n_o(blo_c), .r_o(ro_c), .g_o(go_c), .b_o(bo_c));
osd_overlay oa (.clk(clk), .cb_we(cb_we), .cb_a(cb_a), .cb_d(cb_d), .show(show), .clk_px(c25), .rst_px_n(rst25),
    .hs_i(hs_a), .vs_i(vs_a), .blank_n_i(bl_a), .r_i(r_a), .g_i(g_a), .b_i(b_a),
    .hs_o(hso_a), .vs_o(vso_a), .blank_n_o(blo_a), .r_o(ro_a), .g_o(go_a), .b_o(bo_a), .f_a(fa_a), .f_q(fq_a));
osd_overlay ob (.clk(clk), .cb_we(cb_we), .cb_a(cb_a), .cb_d(cb_d), .show(show), .clk_px(c40), .rst_px_n(rst40),
    .hs_i(hs_b), .vs_i(vs_b), .blank_n_i(bl_b), .r_i(r_b), .g_i(g_b), .b_i(b_b),
    .hs_o(hso_b), .vs_o(vso_b), .blank_n_o(blo_b), .r_o(ro_b), .g_o(go_b), .b_o(bo_b), .f_a(fa_b), .f_q(fq_b));
ocheck #(.NAME("VGA")) ca (.clk_px(c25), .show(show), .hs_i(hs_a), .vs_i(vs_a), .blank_n_i(bl_a),
    .r_i(r_a), .g_i(g_a), .b_i(b_a), .hs_o(hso_a), .vs_o(vso_a), .blank_n_o(blo_a), .r_o(ro_a), .g_o(go_a), .b_o(bo_a));
ocheck #(.NAME("SVGA")) cb (.clk_px(c40), .show(show), .hs_i(hs_b), .vs_i(vs_b), .blank_n_i(bl_b),
    .r_i(r_b), .g_i(g_b), .b_i(b_b), .hs_o(hso_b), .vs_o(vso_b), .blank_n_o(blo_b), .r_o(ro_b), .g_o(go_b), .b_o(bo_b));
integer errors = 0;
initial begin
    for (i = 0; i < 864; i = i + 1) cells[i] = { 2'd0, 7'h20 };
    repeat (4) @(posedge c40); rst25 = 1; rst40 = 1;
    for (i = 0; i < 864; i = i + 1) wcell(i, { 2'd0, 7'h20 });
    wcell(0, { 2'd3, 7'h43 });          // 'C', title colour, top left
    wcell(1, { 2'd3, 7'h44 });
    wcell(72 + 71, { 2'd1, 7'h42 });    // 'B' inverted, row 1 right
    wcell(3 * 72 + 5, { 2'd0, 7'h41 }); // 'A' normal
    wcell(3 * 72 + 6, { 2'd2, 7'h67 }); // 'g' grey (descender)
    wcell(3 * 72 + 39, { 2'd0, 7'h4D });// 'M' past the old box's right edge
    for (i = 64; i <= 66; i = i + 1) wcell(4 * 72 + i, { 2'd0, 7'h2E });  // "..." at a name's end
    wcell(4 * 72 + 70, { 2'd0, 7'h19 });// the arrow column
    wcell(11 * 72 + 1, { 2'd0, 7'h18 });// arrows
    wcell(11 * 72 + 2, { 2'd0, 7'h19 });
    wcell(5 * 72 + 1, { 2'd1, 7'h10 }); // ► inverted
    wcell(863, { 2'd0, 7'h5A });        // 'Z' bottom right
end
// the menu on from 25 ms to 75 ms (a frame is ~14 ms on one path, ~17 ms on the other): frames with a change in them
// are not checked; at least two shown and one plain frame per path must be
initial begin
    #25000000 show = 1;
    #50000000 show = 0;
    #30000000;
    errors = ca.errors + cb.errors + cc.errors;
    if (ca.shown < 2 || ca.plain < 1 || cb.shown < 2 || cb.plain < 1 || cc.shown < 2 || cc.plain < 1) begin
        errors = errors + 1; $display("FAIL frames checked: VGA %0d shown %0d plain, SVGA %0d / %0d, VGA 720 %0d / %0d",
                                      ca.shown, ca.plain, cb.shown, cb.plain, cc.shown, cc.plain);
    end
    if (errors == 0) $display("tb_osd_overlay: PASS"); else $display("tb_osd_overlay: FAIL (%0d)", errors);
    $finish;
end
endmodule
