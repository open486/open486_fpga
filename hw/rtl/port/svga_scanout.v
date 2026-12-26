// Linear-framebuffer scanout for the ASVGA graphics modes.
//
// Modes (ASVGA XRES x YRES, 8 or 16 bpp; anything else is not shown):
//   0  640x480  @ 60 Hz   25.175 MHz (board: 25.166)   800 x 525   -hsync -vsync
//   1  800x600  @ 60 Hz   40.000 MHz                  1056 x 628   +hsync +vsync
//   2 1024x768  @ 60 Hz   65.000 MHz (board: 64.951)
//                                                     1344 x 806   -hsync -vsync
// clk_sel tells the clock mux which pixel clock to use (clk domain, from the mode).
//
// DMA side (ui_clk): reads the frame from DDR3 through the MIG arbiter in
// ddr3_bridge (sc_* port, one 16-byte line per request, in order), row by row
// with the ASVGA stride, into a dual-clock FIFO, keeping requests in flight while the
// FIFO has room for them.
// Pixel side (clk_px): 16 bpp = RGB565, 8 pixels per 128-bit word; 8 bpp = palette
// index, 16 pixels per word (pixel 0 in the low bits). The palette is the VGA DAC:
// writes to ports 0x3C8 (index) / 0x3C9 (R, G, B) are snooped by pc_soc and arrive on
// pal_*; values are 6-bit unless the ASVGA "8-bit DAC" bit is set.
// Frame alignment: during vertical blanking the pixel side holds the FIFO in reset for
// 8 lines; the DMA side drops the reads still in flight and restarts at row 0 when the
// reset ends, so an underflow (shown as dark red) never outlives a frame.
module svga_scanout #(
    parameter LINE_BITS = 24,                   // DDR3 line address width (16-byte lines)
    parameter [LINE_BITS-1:0] FB_LINE = 24'h800000,  // framebuffer base: DDR3 byte 0x08000000
    parameter ABITS = 7                         // FIFO depth 2**ABITS lines
)(
    // mode (clk domain registers, quasi-static: change only while the mode is being set)
    input               clk,
    input               mode_enabled,
    input       [15:0]  mode_xres,
    input       [15:0]  mode_yres,
    input       [7:0]   mode_bpp,
    input               mode_dac8,              // palette values are 8-bit
    input       [23:0]  mode_start,             // byte offset of pixel (0,0)
    input       [17:0]  mode_stride,            // bytes per row
    output reg  [1:0]   clk_sel,                // pixel clock: 0 = 25 MHz, 1 = 40, 2 = 65
    input       [47:0]  pos,                    // picture position (ASVGA 24h-22h): { 1024x768, 800x600, 640x480 } x
                                                // { V lines down, H pixels right }: the syncs move the other way

    // hardware cursor (clk domain registers, quasi-static): 32x32, Windows' AND mask + an XOR image of up to 4
    // colours (docs/ACCEL_2D.md): RAM words 0-31 the AND rows, 32-63 / 64-95 the XOR colour code's bit 0 / bit 1
    // rows (pixel 0 of a row in bit 31); on screen, per colour channel: (pixel AND and-bit) XOR colour[code]
    // (cur_col: the 4 colours, 24-bit RGB each, code 0 in the low bits); position = the top-left corner
    input               cur_en,
    input  signed [11:0] cur_x,
    input  signed [11:0] cur_y,
    input               cur_we,
    input       [6:0]   cur_wa,
    input       [31:0]  cur_wd,
    input       [95:0]  cur_col,
    // (D3) the one-write display start was written (clk): flip pending until the scanout has taken it
    input               ds_we,
    output reg          flip_pend,              // (clk)
    // (D3) status for the blitter's page: the line being scanned (0 = the first visible one, counting on through
    // blanking) and "in vertical blank", sampled at each line's start (clk_px); st_tog toggles with each new sample,
    // which is stable for a whole line - the reader takes it a few of its clocks after seeing the toggle
    output reg  [11:0]  st_line,
    output reg          st_vb,
    output reg          st_tog,
    // palette writes (clk domain)
    input               pal_we,
    input       [7:0]   pal_index,
    input       [23:0]  pal_rgb,                // { R, G, B } as written

    // DMA (ui_clk)
    input               ui_clk,
    input               ui_rst,
    output reg          sc_req,
    output reg  [LINE_BITS-1:0] sc_line,
    input               sc_ack,                 // request accepted this cycle
    input               sc_data_valid,
    input       [127:0] sc_data,

    // video (clk_px: the selected pixel clock)
    input               clk_px,
    input               rst_px_n,
    output              active,                 // a supported ASVGA mode is on (clk_px)
    output reg          hs,
    output reg          vs,
    output reg          blank_n,
    output reg          vretrace,               // (H2) in vertical sync, whatever the mode's sync polarity
    output reg  [7:0]   r,
    output reg  [7:0]   g,
    output reg  [7:0]   b,

    // debug (VIDEO_DBG), gray-coded running counts: words the pixel side skipped (FIFO empty
    // when one was due; clk_px) and words dropped because the FIFO was full (ui_clk); reads
    // still counted in flight when each frame's FIFO reset ended (ui_clk; should be 0)
    output reg  [7:0]   dbg_uf_gray,
    output reg  [7:0]   dbg_ovf_gray,
    output reg  [7:0]   dbg_inflight,
    output      [7:0]   dbg_mode_drops          // (clk domain)
);

// ================================================================ mode decode (clk)
wire m640  = mode_xres == 16'd640  && mode_yres == 16'd480;
wire m800  = mode_xres == 16'd800  && mode_yres == 16'd600;
wire m1024 = mode_xres == 16'd1024 && mode_yres == 16'd768;
wire bpp_ok = mode_bpp == 8'd8 || mode_bpp == 8'd16;
wire mode_ok = mode_enabled && bpp_ok && (m640 || m800 || m1024);
wire [1:0] mode_id = m1024 ? 2'd2 : m800 ? 2'd1 : 2'd0;

reg       ok_c;
reg [1:0] id_c;
reg       bpp8_c;
reg [7:0] dbg_drops;                            // VIDEO_DBG: times the mode stopped being valid (wraps)
always @(posedge clk) begin
    if (ok_c && !mode_ok) dbg_drops <= dbg_drops + 8'd1;
    ok_c    <= mode_ok;
    id_c    <= mode_id;
    bpp8_c  <= mode_bpp == 8'd8;
    clk_sel <= mode_ok ? mode_id : 2'd0;
end

// ================================================================ (D3) flip pending (clk)
// Set by a one-write display start; cleared at the end of a FIFO-reset window (where the DMA side takes the start)
// that began after the write - a write inside a window waits for the next frame's (shown maybe a frame earlier than
// reported: safe). The toggles come from clk_px through 3 flops; a window lasts 8 lines, far longer.
reg w_tog_s, w_tog_e;                           // (clk_px, below)
(* ASYNC_REG = "TRUE" *) reg [2:0] ws_s, we_s;
reg arm;
always @(posedge clk) begin
    ws_s <= { ws_s[1:0], w_tog_s };
    we_s <= { we_s[1:0], w_tog_e };
    if (ds_we) begin flip_pend <= 1'b1; arm <= 1'b0; end
    else begin
        if (ws_s[2] != ws_s[1] && flip_pend) arm <= 1'b1;
        if (we_s[2] != we_s[1] && arm) begin flip_pend <= 1'b0; arm <= 1'b0; end
    end
    if (!ok_c) begin flip_pend <= 1'b0; arm <= 1'b0; end
end

// ================================================================ palette (written in clk, read in clk_px)
(* ram_style = "block" *) reg [23:0] pal [0:255];
always @(posedge clk) if (pal_we) pal[pal_index] <= pal_rgb;

// ================================================================ pixel side
(* ASYNC_REG = "TRUE" *) reg [1:0] ok_s;
reg [1:0] id_p;
reg       bpp8_p, dac8_p;
always @(posedge clk_px) begin
    ok_s   <= { ok_s[0], ok_c };
    id_p   <= id_c;                             // quasi-static (stable whenever ok_s is set)
    bpp8_p <= bpp8_c;
    dac8_p <= mode_dac8;
end
assign active = ok_s[1];
assign dbg_mode_drops = dbg_drops;

// timing for the current mode
reg [10:0] h_vis, h_ss, h_se, h_tot, v_vis, v_ss, v_se, v_tot;
reg        h_pos, v_pos;                        // sync polarity: 1 = positive
always @(posedge clk_px) begin
    case (id_p)
    2'd1: begin
        h_vis <= 11'd800;  h_ss <= 11'd840;  h_se <= 11'd968;  h_tot <= 11'd1056;
        v_vis <= 11'd600;  v_ss <= 11'd601;  v_se <= 11'd605;  v_tot <= 11'd628;
        h_pos <= 1'b1;     v_pos <= 1'b1;
    end
    2'd2: begin
        h_vis <= 11'd1024; h_ss <= 11'd1048; h_se <= 11'd1184; h_tot <= 11'd1344;
        v_vis <= 11'd768;  v_ss <= 11'd771;  v_se <= 11'd777;  v_tot <= 11'd806;
        h_pos <= 1'b0;     v_pos <= 1'b0;
    end
    default: begin
        h_vis <= 11'd640;  h_ss <= 11'd656;  h_se <= 11'd752;  h_tot <= 11'd800;
        v_vis <= 11'd480;  v_ss <= 11'd490;  v_se <= 11'd492;  v_tot <= 11'd525;
        h_pos <= 1'b0;     v_pos <= 1'b0;
    end
    endcase
end
// picture position: H pixels right / V lines down = the syncs that much earlier (line and frame lengths unchanged)
reg [10:0] dh, dv;
always @(posedge clk_px) begin
    dh <= { { 3{ pos[id_p * 16 + 7] } },  pos[id_p * 16 +: 8] };
    dv <= { { 3{ pos[id_p * 16 + 15] } }, pos[id_p * 16 + 8 +: 8] };
end
reg [10:0] hs_a, hs_b, vs_a, vs_b;              // sync start / end after the shift
always @(posedge clk_px) begin
    hs_a <= h_ss - dh; hs_b <= h_se - dh;
    vs_a <= v_ss - dv; vs_b <= v_se - dv;
end

reg [10:0] hc, vc;
always @(posedge clk_px) begin
    if (!rst_px_n || !active) begin
        hc <= 11'd0; vc <= 11'd0;
    end else if (hc >= h_tot - 1) begin
        hc <= 11'd0;
        vc <= (vc >= v_tot - 1) ? 11'd0 : vc + 11'd1;
    end else hc <= hc + 11'd1;
end

wire vis = hc < h_vis && vc < v_vis;

// (D3) status snapshot at each line's start, and the FIFO-reset window's start / end (the end is where the DMA side
// takes the display start) as toggles for the clk side's flip pending
always @(posedge clk_px) begin
    if (!rst_px_n) begin st_tog <= 1'b0; w_tog_s <= 1'b0; w_tog_e <= 1'b0; st_line <= 12'd0; st_vb <= 1'b0; end
    else if (active && hc == 11'd0) begin
        st_line <= { 1'b0, vc }; st_vb <= vc >= v_vis; st_tog <= !st_tog;
        if (vc == v_se) w_tog_s <= !w_tog_s;
        if (vc == v_se + 11'd8) w_tog_e <= !w_tog_e;
    end
end
// FIFO reset for the 8 lines after the (nominal) vertical sync: the DMA side takes the display start at the end of
// it, so a start written during the retrace a program sees in 3DAh (s1_vr, also nominal) is shown in the next frame
// (VBE 4F07h BL=80h page flips). Before 5 Dec 2026 the window was lines v_vis+2..9, before the sync in 640x480:
// such a write showed a frame late. Back porch after the window: 25 / 15 / 21 lines (640 / 800 / 1024) to refill.
wire px_fifo_rst = !rst_px_n || !active || (vc >= v_se && vc < v_se + 11'd8);

wire [127:0] f_data;
wire         f_empty;
wire         word_end = bpp8_p ? (hc[3:0] == 4'd15) : (hc[2:0] == 3'd7);
// Underflow: a word due with the FIFO empty is skipped (owe + 1); once data is there again the pixel side throws away
// as many words as it skipped, so the rest of the line stays in place - a starved moment shows as a short wrong
// segment instead of shifting the rest of the frame by 8 pixels or half a row (seen on the board under memory load,
// 22 Nov 2026). The frame's FIFO reset clears the debt with everything else.
reg  [7:0]   owe;
wire         due   = active && vis && word_end;
wire         f_pop = active && !f_empty && (due || owe != 8'd0);
always @(posedge clk_px) begin
    if (px_fifo_rst) owe <= 8'd0;
    else if (due && f_empty) owe <= owe + 8'd1;                 // skipped a slot
    else if (!due && f_pop) owe <= owe - 8'd1;                  // a thrown-away word pays one back
end
reg  [7:0]   uf_bin;
always @(posedge clk_px) begin
    if (!rst_px_n) begin uf_bin <= 8'd0; dbg_uf_gray <= 8'd0; end
    else begin
        if (active && vis && word_end && f_empty) uf_bin <= uf_bin + 8'd1;
        dbg_uf_gray <= uf_bin ^ (uf_bin >> 1);
    end
end

// hardware cursor image (written from clk, read from clk_px: LUT RAM, asynchronous reads)
(* ram_style = "distributed" *) reg [31:0] cur_ram [0:95];
// (sys100 P11) written a clock later, from registers (the bus's grant was the write enable)
reg         cw_we;
reg  [6:0]  cw_a;
reg  [31:0] cw_d;
always @(posedge clk) begin cw_we <= cur_we; cw_a <= cur_wa; cw_d <= cur_wd; end
always @(posedge clk) if (cw_we) cur_ram[cw_a] <= cw_d;
wire signed [12:0] cdx = $signed({ 2'b00, hc }) - cur_x;
wire signed [12:0] cdy = $signed({ 2'b00, vc }) - cur_y;
wire        c_in = cur_en && cdx >= 0 && cdx < 32 && cdy >= 0 && cdy < 32;

// stage 1: pick the pixel (FWFT: f_data is the current word); start the palette read
reg [15:0] px16;
reg        s1_ok, s1_vis, s1_hs, s1_vs, s1_vr;
always @(posedge clk_px) begin
    px16   <= f_data[hc[2:0]*16 +: 16];
    s1_ok  <= !f_empty;
    s1_vis <= vis;
    s1_hs  <= (hc >= hs_a && hc < hs_b) ~^ h_pos;   // h_pos while in sync, else !h_pos
    s1_vs  <= (vc >= vs_a && vc < vs_b) ~^ v_pos;
    s1_vr  <= vc >= v_ss && vc < v_se;                 // nominal: not moved by the display position (dv)
end
reg        s1_cin;
reg [31:0] s1_cand, s1_cx0, s1_cx1;
reg [4:0]  s1_cx;
always @(posedge clk_px) begin
    s1_cin  <= c_in;
    s1_cand <= cur_ram[{ 2'd0, cdy[4:0] }];
    s1_cx0  <= cur_ram[{ 2'd1, cdy[4:0] }];
    s1_cx1  <= cur_ram[{ 2'd2, cdy[4:0] }];
    s1_cx   <= cdx[4:0];
end
reg [23:0] pal_q;
always @(posedge clk_px) pal_q <= pal[f_data[hc[3:0]*8 +: 8]];

// stage 2: align the 16 bpp path with the palette read
reg [15:0] s2_px16;
reg        s2_ok, s2_vis, s2_hs, s2_vs;
reg        s2_cin, s2_ca;
reg [23:0] s2_cc;                               // the XOR colour
always @(posedge clk_px) begin
    s2_cin  <= s1_cin;
    s2_ca   <= s1_cand[5'd31 - s1_cx];
    s2_cc   <= cur_col[{ s1_cx1[5'd31 - s1_cx], s1_cx0[5'd31 - s1_cx] } * 24 +: 24];
end
always @(posedge clk_px) begin
    s2_px16 <= px16;
    s2_ok   <= s1_ok;
    s2_vis  <= s1_vis;
    s2_hs   <= s1_hs;
    s2_vs   <= s1_vs;
end
reg [23:0] s2_pal;
always @(posedge clk_px) s2_pal <= pal_q;

// stage 3: output registers
function [7:0] dac(input [7:0] v, input eight);
    dac = eight ? v : { v[5:0], v[5:4] };      // 6-bit DAC values scaled to 8 bits
endfunction
always @(posedge clk_px) begin : out3
    reg [7:0] pr, pg, pb;
    hs      <= s2_hs;
    vs      <= s2_vs;
    blank_n <= s2_vis;
    vretrace <= s1_vr;
    if (!s2_ok)      begin pr = 8'h60; pg = 8'd0; pb = 8'd0; end                // underflow
    else if (bpp8_p) begin
        pr = dac(s2_pal[23:16], dac8_p);
        pg = dac(s2_pal[15:8],  dac8_p);
        pb = dac(s2_pal[7:0],   dac8_p);
    end else begin
        pr = { s2_px16[15:11], s2_px16[15:13] };
        pg = { s2_px16[10:5],  s2_px16[10:9]  };
        pb = { s2_px16[4:0],   s2_px16[4:2]   };
    end
    if (s2_cin) begin                           // the hardware cursor: (pixel AND a) XOR colour
        pr = ({ 8{ s2_ca } } & pr) ^ s2_cc[23:16];
        pg = ({ 8{ s2_ca } } & pg) ^ s2_cc[15:8];
        pb = ({ 8{ s2_ca } } & pb) ^ s2_cc[7:0];
    end
    if (!s2_vis) begin r <= 8'd0; g <= 8'd0; b <= 8'd0; end
    else         begin r <= pr;   g <= pg;   b <= pb;   end
end

// ================================================================ DMA side
// px_fifo_rst is combinational (compares on vc): it can glitch as vc changes, and a glitch caught by ui_clk reset the
// FIFO's write side in the middle of a frame - that frame showed shifted by the words then buffered (8 pixels, half
// a row; 640x480 only, a few times a minute, worse in some builds: the board's "sideways jumps", 22 Nov 2026).
// Only a register crosses into ui_clk now.
reg px_fifo_rst_q;
always @(posedge clk_px) px_fifo_rst_q <= px_fifo_rst;
(* ASYNC_REG = "TRUE" *) reg [2:0] rst_u;
always @(posedge ui_clk) rst_u <= { rst_u[1:0], px_fifo_rst_q };
wire u_fifo_rst = ui_rst || rst_u[2];

wire [ABITS:0] f_count;
wire           f_full;

async_fifo #(.WIDTH(128), .ABITS(ABITS)`ifdef SCAN_BRAM , .BRAM(1)`endif) fifo (
    .wr_clk(ui_clk),  .wr_rst(u_fifo_rst), .wr_en(sc_data_valid && !u_fifo_rst), .wr_data(sc_data),
    .full(f_full), .wr_count(f_count),
    .rd_clk(clk_px),  .rd_rst(px_fifo_rst), .rd_en(f_pop), .rd_data(f_data), .empty(f_empty)
);

// mode values into ui_clk (stable while the scanout runs)
reg [LINE_BITS-1:0] start_line_u;
reg [13:0]          stride_lines_u;
reg [7:0]           words_u;                    // 16-byte words per row (last index)
reg [9:0]           rows_u;                     // rows (last index)
// (D3) the display start crosses from clk and now changes at any time (one-write flips): taken only when two
// samples in a row agree, so a sample caught mid-change never becomes a frame's start
reg [19:0] st_s1, st_s2;
always @(posedge ui_clk) begin
    st_s1 <= mode_start[23:4];
    st_s2 <= st_s1;
    if (st_s1 == st_s2) start_line_u <= FB_LINE + st_s2;
    stride_lines_u <= mode_stride[17:4];
    words_u        <= (bpp8_c ? mode_xres[11:4] : mode_xres[10:3]) - 8'd1;
    rows_u         <= mode_yres[9:0] - 10'd1;
end

reg [ABITS:0]       inflight;                   // requested, data not yet arrived
// simulation only: +sc_stall_at=N +sc_stall_len=M holds the DMA side's requests for M ui_clk cycles from cycle N
// (a DDR3 stall, to test the pixel side's underflow handling)
reg sim_stall = 1'b0;
// synthesis translate_off
integer st_at = 0, st_len = 0, st_c = 0;
initial begin if (!$value$plusargs("sc_stall_at=%d", st_at)) st_at = 0; if (!$value$plusargs("sc_stall_len=%d", st_len)) st_len = 0; end
always @(posedge ui_clk) begin st_c <= st_c + 1; sim_stall <= st_at != 0 && st_c >= st_at && st_c < st_at + st_len; end
// synthesis translate_on
wire [15:0]         inflight_w = inflight;
reg [LINE_BITS-1:0] row_line;                   // first line of the current row
reg [7:0]           col;                        // line within the row
reg [9:0]           row;
reg                 done;                       // whole frame requested

reg  [7:0] ovf_bin;
reg        u_rst_d;
always @(posedge ui_clk) begin
    u_rst_d <= u_fifo_rst;
    if (ui_rst) begin ovf_bin <= 8'd0; dbg_ovf_gray <= 8'd0; dbg_inflight <= 8'd0; end
    else begin
        if (sc_data_valid && !u_fifo_rst && f_full) ovf_bin <= ovf_bin + 8'd1;
        dbg_ovf_gray <= ovf_bin ^ (ovf_bin >> 1);
        if (u_rst_d && !u_fifo_rst) dbg_inflight <= inflight_w[7:0];
    end
end
// (at most 96 reads in flight: the bridge's read-owner tag FIFO has 256 places, shared with the system side)
wire room = ({1'b0, f_count} + {1'b0, inflight} + 2) < (1 << ABITS) && inflight < 96;

always @(posedge ui_clk) begin
    if (ui_rst) inflight <= 0;
    else        inflight <= inflight + ((sc_req && sc_ack) ? 1'b1 : 1'b0) - (sc_data_valid ? 1'b1 : 1'b0);
end

always @(posedge ui_clk) begin
    if (u_fifo_rst) begin
        // data for reads still in flight is dropped (wr_en is gated by the reset); they
        // all land long before the reset (8 video lines) ends
        sc_req <= 1'b0;
        row_line <= start_line_u; col <= 8'd0; row <= 10'd0; done <= 1'b0;
    end else begin
        if (sc_req && sc_ack) begin
            sc_req <= 1'b0;
            if (col == words_u) begin
                col <= 8'd0;
                row_line <= row_line + stride_lines_u;
                row <= row + 10'd1;
                if (row == rows_u) done <= 1'b1;
            end else col <= col + 8'd1;
        end else if (!sc_req && !done && room && !sim_stall) begin
            sc_req  <= 1'b1;
            sc_line <= row_line + col;
        end
    end
end

endmodule
