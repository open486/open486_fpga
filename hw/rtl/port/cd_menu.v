// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The CD-ROM disc menu (docs/IDE_SD.md "The disc menu"): opened by the hotkey (kbd_hotkey.v), drawn over the picture by
// osd_overlay.v from a character buffer this module writes (72 x 12 cells: { attribute (2 bits), character (7 bits) },
// cell = row * 72 + column; attributes 0 normal, 1 selected (inverted), 2 cannot be chosen (grey), 3 the title).
//
//   row 0     " CD-ROM"
//   rows 2-9  the list, 8 lines from `top`: item 0 "(no disc)", item i the drive's disc i - 1 (its table's name); a
//             ► (10h) in column 1 marks the disc in the drive; columns 3-66 the name (64 characters; "..." in 64-66 when the
//             file's name was longer: the table's flag); column 70 ↑ / ↓ (18h / 19h) when there is more above / below
//   row 11    " ↑↓ select  Enter load  Esc close"
//
// When it opens it reads the drive's disc table (ide_sd.v's second read port, one clock of latency): the discs are the
// slots up to the first without a name, each "too fragmented" (dword 16 bit 24) one grey and skipped by the selection;
// dword 16 bit 25: the name was cut at 64 characters.
// Keys (kev / kcode = { E0, set 2 code }, makes only): Up / Down (also keypad 8 / 2), PgUp / PgDn (8 lines), Home / End,
// a letter or digit (the first disc whose name starts with it, case ignored), Enter (load the selected item: a disc,
// or "no disc"), Esc or Scroll Lock (close, no change). The list is drawn again after every move (~2,600 clocks) and
// shown once it is complete (`show`).
// Enter: the drive ejects and loads the disc (ld_*: eject + load, so the next command gets UNIT ATTENTION), and, if the
// choice differs from the disc that was in the drive, a settings-flash record (nv_*: the disc's flags, its name's
// CRC-16 - CCITT, FFFFh, of its first 32 bytes, as the BIOS's cd_ident - and its size) for flash_nv.v to write, so the choice
// is the one restored at the next power-up.
// FLOPPY (docs/FLOPPY.md): two lists, " CD-ROM" and " Floppy A:", in row 0 (the one shown white, the other grey); Left /
// Right / Tab change over, and the menu opens with the list it last showed. The floppy images are the table's second
// half (32 more slots, the same dwords 0-17); Enter then loads the floppy drive (ld_fd) and the record is type 4 (nv_fd).
// With the drive off or its table not given yet (drv_ok = 0) the list is "(no disc)" alone and Enter changes nothing.
module cd_menu #(
    parameter integer CD_DISCS = 32
)(
    input               clk,
    input               rst_n,

    input               open,                   // kbd_hotkey: the menu has the keyboard
    output reg          close,                  // ... give it back (a pulse)
    input               kev,
    input       [8:0]   kcode,

    output reg  [12:0]  t_a,                    // the drive's disc table (32 dwords per disc), read data the clock after
    input       [31:0]  t_q,
    input               drv_ok,                 // the drive is on and its table complete
    input               m_present,              // the disc in the drive
    input       [7:0]   m_idx,
    input               f_ok,                   // (FLOPPY) the same for the floppy drive
    input               f_present,
    input       [7:0]   f_idx,

    output reg          ld_req,                 // load: eject, then disc ld_idx unless ld_none (a pulse)
    output reg          ld_none,
    output reg  [7:0]   ld_idx,

    output              ld_fd,                  // (FLOPPY) ld_* and nv_*: the floppy drive's
    output reg          nv_req,                 // the record for the settings flash (a pulse)
    output reg  [7:0]   nv_flags,               // bit 0: a disc chosen
    output reg  [15:0]  nv_ncrc,
    output reg  [31:0]  nv_size,

    output              busy,                   // the menu is at work (the table's port is its own)
    output reg          show,                   // the overlay is on
    output reg          cb_we,                  // the character buffer
    output reg  [9:0]   cb_a,
    output reg  [8:0]   cb_d
);
localparam integer DB = (CD_DISCS >= 128) ? 7 : (CD_DISCS >= 64) ? 6 : 5;   // as ide_sd.v
localparam integer TB = DB + 5;

`ifdef FLOPPY
localparam FDA = 1'b1;
localparam [575:0] TITLE = { " CD-ROM     Floppy A:", {51{" "}} };
localparam [575:0] HELP  = { " ", 8'h18, 8'h19, " select  ", 8'h1B, 8'h1A, " CD-ROM / floppy  Enter load  Esc close", {21{" "}} };
`else
localparam FDA = 1'b0;
localparam [575:0] TITLE = { " CD-ROM", {65{" "}} };
localparam [575:0] HELP  = { " ", 8'h18, 8'h19, " select  Enter load  Esc close", {39{" "}} };
`endif
localparam [71:0]  NODISC = "(no disc)", NODISK = "(no disk)";
reg         pgq;                                // the list shown: 1 the floppy images
wire        pg = FDA && pgq;
assign      ld_fd = pg;
wire        p_ok  = pg ? f_ok : drv_ok;
wire        p_pr  = pg ? f_present : m_present;
wire [7:0]  p_idx = pg ? f_idx : m_idx;

localparam [3:0] S_IDLE = 4'd0, S_SCAN = 4'd1, S_ADJ = 4'd2, S_REND = 4'd3, S_WAIT = 4'd4, S_MOVE = 4'd5,
                 S_FIND = 4'd6, S_CRC = 4'd7, S_SIZE = 4'd8;
reg  [3:0]  st;
reg  [2:0]  ph;                                 // a table read: 0 address, 1 the RAM reads, 2 t_q valid
reg  [7:0]  n;                                  // discs
reg  [CD_DISCS-1:0] okv;                        // disc i can be loaded
reg  [CD_DISCS-1:0] lngv;                       // disc i's name was cut at 64 characters
reg         lng;                                // (S_REND: the cell's item's)
reg  [7:0]  sel, top, loaded, t, s;             // items: 0 "(no disc)", i = disc i - 1
reg         dn, fb;                             // S_MOVE: searching down / fell back to searching up
reg  [7:0]  letter;
reg  [3:0]  r;                                  // rendering: row, column
reg  [6:0]  c;
reg  [15:0] crc;
reg  [4:0]  bi;                                 // CRC: the bit of the dword
reg  [2:0]  w;                                  // ... the dword
reg  [31:0] dw;
// (sys100 G) the table word's tests registered: S_SCAN and S_FIND decide a clock after t_q
reg         tq_z, tq_l;

function item_ok(input [7:0] i);
    item_ok = i == 8'd0 || okv[i - 8'd1];
endfunction

// set 2 -> a lower-case letter / digit, 0 none
function [7:0] key_char(input [8:0] k);
    case (k)
    9'h01C: key_char = "a"; 9'h032: key_char = "b"; 9'h021: key_char = "c"; 9'h023: key_char = "d";
    9'h024: key_char = "e"; 9'h02B: key_char = "f"; 9'h034: key_char = "g"; 9'h033: key_char = "h";
    9'h043: key_char = "i"; 9'h03B: key_char = "j"; 9'h042: key_char = "k"; 9'h04B: key_char = "l";
    9'h03A: key_char = "m"; 9'h031: key_char = "n"; 9'h044: key_char = "o"; 9'h04D: key_char = "p";
    9'h015: key_char = "q"; 9'h02D: key_char = "r"; 9'h01B: key_char = "s"; 9'h02C: key_char = "t";
    9'h03C: key_char = "u"; 9'h02A: key_char = "v"; 9'h01D: key_char = "w"; 9'h022: key_char = "x";
    9'h035: key_char = "y"; 9'h01A: key_char = "z";
    9'h045: key_char = "0"; 9'h016: key_char = "1"; 9'h01E: key_char = "2"; 9'h026: key_char = "3";
    9'h025: key_char = "4"; 9'h02E: key_char = "5"; 9'h036: key_char = "6"; 9'h03D: key_char = "7";
    9'h03E: key_char = "8"; 9'h046: key_char = "9";
    default: key_char = 8'd0;
    endcase
endfunction
function [7:0] lower(input [7:0] ch);
    lower = (ch >= "A" && ch <= "Z") ? ch + 8'h20 : ch;
endfunction

// the cell being drawn (S_REND, ph 2)
wire [7:0]  ln    = { 4'd0, r } - 8'd2;          // list line
wire [7:0]  item  = top + ln;
wire [DB-1:0] item_i = item[DB-1:0] - 1'b1;      // (its slot)
wire [6:0]  nc    = c - 7'd3;                     // name column
wire [7:0]  nb    = t_q[8 * nc[1:0] +: 8];
wire [7:0]  nch   = nb == 8'd0 ? " " : (nb < 8'h20 || nb >= 8'h80) ? "?" : nb;
reg  [7:0]  ch;
reg  [1:0]  at;
always @(*) begin
    ch = " "; at = 2'd0;
    if (r == 4'd0) begin ch = TITLE[8 * (71 - c) +: 8]; at = (FDA && (c >= 7'd9) != pg) ? 2'd2 : 2'd3; end
    else if (r == 4'd11) ch = HELP[8 * (71 - c) +: 8];
    else if (r >= 4'd2 && r <= 4'd9 && item <= n) begin
        if (c == 7'd1 && item == loaded) ch = 8'h10;
        else if (c >= 7'd3 && c <= 7'd66) ch = item == 8'd0 ? (nc < 7'd9 ? (pg ? NODISK[8 * (8 - nc) +: 8] : NODISC[8 * (8 - nc) +: 8]) : " ") :
                                                (lng && nc >= 7'd61) ? "." : nch;
        else if (c == 7'd70 && ln == 8'd0 && top != 8'd0) ch = 8'h18;
        else if (c == 7'd70 && ln == 8'd7 && top + 8'd8 <= n) ch = 8'h19;
        if (c <= 7'd69) at = item == sel ? 2'd1 : !item_ok(item) ? 2'd2 : 2'd0;
    end
end

assign busy = open || st != S_IDLE;
always @(posedge clk) begin
    tq_z <= t_q == 32'd0; tq_l <= lower(t_q[7:0]) == letter;
    close <= 1'b0; ld_req <= 1'b0; nv_req <= 1'b0; cb_we <= 1'b0;
    if (!rst_n) begin
        st <= S_IDLE; ph <= 3'd0; show <= 1'b0; n <= 8'd0; okv <= {CD_DISCS{1'b0}}; lngv <= {CD_DISCS{1'b0}};
        sel <= 8'd0; top <= 8'd0; loaded <= 8'd0; t_a <= 13'd0; pgq <= 1'b0;
        ld_none <= 1'b0; ld_idx <= 8'd0; nv_flags <= 8'd0; nv_ncrc <= 16'd0; nv_size <= 32'd0;
    end else case (st)
    S_IDLE: if (open && !close) begin
        st <= S_SCAN; s <= 8'd0; ph <= 3'd0; n <= 8'd0; okv <= {CD_DISCS{1'b0}};
    end
    S_SCAN: begin                                       // the discs: names (dword 0), flags (dword 16)
        ph <= ph + 3'd1;
        case (ph)
        3'd0: t_a <= { pg, s[DB-1:0], 5'd0 };
        3'd3: if (!p_ok || tq_z) ph <= 3'd7; else t_a <= { pg, s[DB-1:0], 5'd16 };
        3'd5: begin
            okv[s[DB-1:0]] <= !t_q[24]; lngv[s[DB-1:0]] <= t_q[25];
            n <= s + 8'd1; s <= s + 8'd1; ph <= 3'd0;
            if (s == CD_DISCS - 1 || (pg && s == 8'd31)) ph <= 3'd7;
        end
        3'd7: begin
            loaded <= (p_pr && p_idx < n) ? p_idx + 8'd1 : 8'd0;
            sel    <= (p_pr && p_idx < n) ? p_idx + 8'd1 : 8'd0;
            top    <= 8'd0;
            st     <= S_ADJ;
        end
        default: ;
        endcase
    end
    S_ADJ: begin                                        // the selected line on screen, then draw
        if (sel < top) top <= sel;
        else if (sel >= top + 8'd8) top <= sel - 8'd7;
        st <= S_REND; r <= 4'd0; c <= 7'd0; ph <= 3'd0; cb_a <= 10'd0;
    end
    S_REND: begin
        ph <= ph + 3'd1;
        if (ph == 3'd0) t_a <= { pg, item_i, 1'b0, nc[5:2] };
        if (ph == 3'd1) lng <= lngv[item[DB-1:0] - 1'b1];
        if (ph == 3'd2) begin
            cb_we <= 1'b1; cb_d <= { at, ch[6:0] }; ph <= 3'd0;
            if (c == 7'd71) begin
                c <= 7'd0; r <= r + 4'd1;
                if (r == 4'd11) begin st <= S_WAIT; show <= 1'b1; end
            end else c <= c + 7'd1;
        end
        if (ph == 3'd0 && cb_we) cb_a <= cb_a + 10'd1;
    end
    S_WAIT: if (kev) begin
        st <= S_MOVE; dn <= 1'b0; fb <= 1'b0; t <= sel;
        letter <= key_char(kcode);
        case (kcode)
        9'h175, 9'h075: t <= sel == 8'd0 ? 8'd0 : sel - 8'd1;                                  // Up
        9'h172, 9'h072: begin t <= sel == n ? n : sel + 8'd1; dn <= 1'b1; end                   // Down
        9'h17D, 9'h07D: t <= sel < 8'd8 ? 8'd0 : sel - 8'd8;                                   // PgUp
        9'h17A, 9'h07A: begin t <= n - sel < 8'd8 ? n : sel + 8'd8; dn <= 1'b1; end             // PgDn
        9'h16C, 9'h06C: t <= 8'd0;                                                             // Home
        9'h169, 9'h069: t <= n;                                                                // End
        9'h076, 9'h07E: begin st <= S_IDLE; show <= 1'b0; close <= 1'b1; end                     // Esc, Scroll Lock
        9'h05A, 9'h15A: begin                                                                  // Enter
            show <= 1'b0; close <= 1'b1; st <= S_IDLE;
            if (p_ok) begin
                ld_req <= 1'b1; ld_none <= sel == 8'd0; ld_idx <= sel - 8'd1;
                if (sel != loaded) begin
                    if (sel == 8'd0) begin
                        nv_req <= 1'b1; nv_flags <= 8'd0; nv_ncrc <= 16'd0; nv_size <= 32'd0;
                    end else begin
                        st <= S_CRC; crc <= 16'hFFFF; w <= 3'd0; ph <= 3'd0;
                    end
                end
            end
        end
        9'h16B, 9'h06B, 9'h174, 9'h074, 9'h00D: if (FDA) begin                                 // Left / Right / Tab
            pgq <= !pgq; st <= S_SCAN; s <= 8'd0; ph <= 3'd0; n <= 8'd0; okv <= {CD_DISCS{1'b0}};
        end else st <= S_WAIT;
        default: if (key_char(kcode) != 8'd0) begin st <= S_FIND; s <= 8'd0; ph <= 3'd0; end
                 else st <= S_WAIT;
        endcase
    end
    S_MOVE: begin                                       // t, or the next one that can be chosen
        if (item_ok(t)) begin sel <= t; st <= S_ADJ; end
        else if (dn && t == n) begin dn <= 1'b0; fb <= 1'b1; t <= t - 8'd1; end
        else if (dn) t <= t + 8'd1;
        else t <= t - 8'd1;
    end
    S_FIND: begin                                       // the first disc whose name starts with `letter`
        ph <= ph + 3'd1;
        if (ph == 3'd0) begin
            if (s >= n) st <= S_WAIT;
            else t_a <= { pg, s[DB-1:0], 5'd0 };
        end
        if (ph == 3'd3) begin
            ph <= 3'd0; s <= s + 8'd1;
            if (tq_l && okv[s[DB-1:0]]) begin sel <= s + 8'd1; st <= S_ADJ; end
        end
    end
    S_CRC: begin                                        // the chosen disc's name: CRC-16 of its first 32 bytes
        if (ph == 3'd0) begin t_a <= { pg, ld_idx[DB-1:0], 2'b00, w }; ph <= 3'd1; end
        else if (ph == 3'd1) ph <= 3'd2;
        else if (ph == 3'd2) begin dw <= t_q; bi <= 5'd0; ph <= 3'd3; end
        else begin                                      // bytes 0-3 of the dword, each from bit 7
            crc <= { crc[14:0], 1'b0 } ^ ((crc[15] ^ dw[{ bi[4:3], ~bi[2:0] }]) ? 16'h1021 : 16'h0000);
            bi <= bi + 5'd1;
            if (bi == 5'd31) begin
                ph <= 3'd0; w <= w + 3'd1;
                if (w == 3'd7) begin st <= S_SIZE; t_a <= { pg, ld_idx[DB-1:0], 5'd17 }; end
            end
        end
    end
    S_SIZE: begin
        ph <= ph + 3'd1;
        if (ph == 3'd2) begin
            nv_req <= 1'b1; nv_flags <= 8'd1; nv_ncrc <= crc; nv_size <= t_q; st <= S_IDLE;
        end
    end
    default: st <= S_IDLE;
    endcase
end

endmodule
