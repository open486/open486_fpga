// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The CD-ROM menu drawn over the picture (docs/IDE_SD.md "The disc menu"): one per video output path, in that path's
// pixel clock domain (pc_soc: the VGA's on clk_vga, the SVGA scanout's on clk_svga; the pins take one or the other).
// It takes the path's registered output (sync, blank, colour) and gives it back PIPE clocks later, with the box mixed
// in while `show` (cd_menu.v, clk domain; two flip-flops here) is on.
// The box: BW x BH pixels, centred in the active picture whatever its size (640x400 / 720x400 text, 640x480, 800x600,
// 1024x768...): a 1-pixel white border, blue inside, and 72 x 12 character cells of 8x16 pixels PAD pixels in from the
// border (586 x 202 pixels: fits the narrowest picture, 640 wide). The cells come from a character buffer (one block RAM per overlay, written by cd_menu on clk: { attribute,
// character }), the glyphs from osd_font.v (shared by the two overlays: f_a / f_q, one clock of latency).
// The position is counted from blank_n alone (no sync polarity): x = the pixel's index in its active line, y = the
// active line's index in the frame, a new frame after a blank of FRAME_GAP clocks (longer than any horizontal blank). The picture's width and height are measured each frame and centre the box in the next.
module osd_overlay #(
    parameter integer BW = 586,                 // the box, border included
    parameter integer BH = 202,
    parameter integer PAD = 5,                  // border to the text
    parameter integer FRAME_GAP = 1024
)(
    input               clk,                    // cd_menu's side
    input               cb_we,
    input       [9:0]   cb_a,
    input       [8:0]   cb_d,
    input               show,

    input               clk_px,
    input               rst_px_n,
    input               hs_i,
    input               vs_i,
    input               blank_n_i,
    input       [7:0]   r_i,
    input       [7:0]   g_i,
    input       [7:0]   b_i,
    output reg          hs_o,
    output reg          vs_o,
    output reg          blank_n_o,
    output reg  [7:0]   r_o,
    output reg  [7:0]   g_o,
    output reg  [7:0]   b_o,

    output      [10:0]  f_a,                    // the font
    input       [7:0]   f_q
);

// ---------------------------------------------------------------- the character buffer (clk -> clk_px)
(* ram_style = "block" *) reg [8:0] cbuf [0:1023];
reg  [9:0]  ca;
reg  [8:0]  cq;
always @(posedge clk) if (cb_we) cbuf[cb_a] <= cb_d;
always @(posedge clk_px) cq <= cbuf[ca];

(* ASYNC_REG = "TRUE" *) reg [1:0] show_s;
always @(posedge clk_px) show_s <= { show_s[0], show };

// ---------------------------------------------------------------- position
reg         hs0, vs0, bl0, bl0_d;
reg  [7:0]  r0, g0, b0;
reg  [10:0] xc, wid, bx;
reg  [10:0] yc, hgt, by;
reg  [10:0] gap;
always @(posedge clk_px) begin
    hs0 <= hs_i; vs0 <= vs_i; bl0 <= blank_n_i; r0 <= r_i; g0 <= g_i; b0 <= b_i;
    bl0_d <= bl0;
    if (!rst_px_n) begin
        xc <= 11'd0; yc <= 11'd0; wid <= 11'd0; hgt <= 11'd0; bx <= 11'd0; by <= 11'd0; gap <= 11'd0;
    end else begin
        xc <= bl0 ? xc + 11'd1 : 11'd0;
        if (bl0) gap <= 11'd0; else if (gap != 11'h7FF) gap <= gap + 11'd1;
        if (!bl0 && bl0_d) begin wid <= xc; yc <= yc + 11'd1; end          // a line's end
        if (!bl0 && gap == FRAME_GAP - 1) begin                             // the vertical blank: a new frame next
            yc  <= 11'd0;
            hgt <= yc;
            bx  <= wid > BW ? (wid - BW) >> 1 : 11'd0;
            by  <= yc > BH ? (yc - BH) >> 1 : 11'd0;
        end
    end
end

// ---------------------------------------------------------------- the pipeline
// 1: position in the box; 2: border / text cell, the buffer's address; 3: the cell; 4: the glyph's row; 5: out
reg  [10:0] px1, py1;
reg         v1;
reg         in2, bd2, tx2;
reg  [2:0]  bit2, bit3, bit4;
reg  [3:0]  ln2, ln3;
reg         in3, bd3, tx3, in4, bd4, tx4;
reg  [1:0]  at4;
reg  [7:0]  r1, g1, b1, r2, g2, b2, r3, g3, b3, r4, g4, b4;
reg  [3:0]  hs_d, vs_d, bl_d;
wire [10:0] tx = px1 - PAD;
wire [10:0] ty = py1 - PAD;
assign f_a = { cq[6:0], ln3 };
always @(posedge clk_px) begin
    hs_d <= { hs_d[2:0], hs0 }; vs_d <= { vs_d[2:0], vs0 }; bl_d <= { bl_d[2:0], bl0 };
    // 1
    px1 <= xc - bx; py1 <= yc - by; v1 <= bl0 && show_s[1];
    r1 <= r0; g1 <= g0; b1 <= b0;
    // 2
    in2  <= v1 && px1 < BW && py1 < BH;
    bd2  <= px1 == 11'd0 || px1 == BW - 1 || py1 == 11'd0 || py1 == BH - 1;
    tx2  <= tx < 11'd576 && ty < 11'd192;
    ca   <= { 6'd0, ty[7:4] } * 10'd72 + { 3'd0, tx[9:3] };
    bit2 <= tx[2:0]; ln2 <= ty[3:0];
    r2 <= r1; g2 <= g1; b2 <= b1;
    // 3 (cq: the cell)
    in3 <= in2; bd3 <= bd2; tx3 <= tx2; bit3 <= bit2; ln3 <= ln2;
    r3 <= r2; g3 <= g2; b3 <= b2;
    // 4 (f_q: the glyph's row)
    in4 <= in3; bd4 <= bd3; tx4 <= tx3; bit4 <= bit3; at4 <= cq[8:7];
    r4 <= r3; g4 <= g3; b4 <= b3;
    // 5
    hs_o <= hs_d[3]; vs_o <= vs_d[3]; blank_n_o <= bl_d[3];
    if (!in4) { r_o, g_o, b_o } <= { r4, g4, b4 };
    else if (bd4) { r_o, g_o, b_o } <= 24'hFFFFFF;
    else if (!tx4) { r_o, g_o, b_o } <= 24'h0000AA;                                                     // padding
    else if (!f_q[3'd7 - bit4]) { r_o, g_o, b_o } <= at4 == 2'd1 ? 24'hFFFFFF : 24'h0000AA;             // background
    else case (at4)                                                                                     // foreground
    2'd0: { r_o, g_o, b_o } <= 24'hFFFFFF;
    2'd1: { r_o, g_o, b_o } <= 24'h0000AA;
    2'd2: { r_o, g_o, b_o } <= 24'h808080;
    default: { r_o, g_o, b_o } <= 24'hFFFF55;
    endcase
end

endmodule
