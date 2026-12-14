// Our VGA, display side (docs/VGA_OWN.md): CRTC timing, the scan-line fetch from DDR3 and the pixel pipeline.
// Registers come from vga_core (clk domain, quasi-static); the font and the DAC are vga_core's block RAMs,
// read here on the pixel clock.
//
// Timing and the pixel pipeline (dot / character / line counters, blanking, sync, overscan, the load points of
// the character clock, shift modes, text attributes, cursor, blink, underline, 9th dot, panning, 256-colour
// pairing, attribute palette, colour select, DAC) follow ao486's vga.v (BSD licence, Aleksander Osman) signal
// for signal, so both draw the same picture from the same registers and memory. What differs is where the
// memory words come from: vga.v read its four plane RAMs at every character clock; here each scan line's
// words are fetched from DDR3 beforehand into a line buffer.
//
// Scan-line fetch:
//   - A descriptor generator in the pixel domain runs vga.v's per-line address logic (start address, row scan,
//     double scan, line compare, character maps, pixel panning) one line ahead: during line u-1 it works out
//     what vga.v computes at the end of line u (the state of line u+1), right after line u-1's last load.
//   - The descriptor { bank, address, row } crosses to ui_clk (toggle handshake; held for a whole line). A scan
//     line's loads walk through a contiguous run of DDR lines (16 bytes = 4 VGA addresses) in every address mode,
//     so the DMA side requests that run (first line from the start address through vga.v's double word / word /
//     byte mapping with bits 13 / 14 replaced by the row scan; length from the mode and hde) on the scanout port
//     and stores the lines in a line memory (2 banks x 128 lines x 16 bytes, block RAM).
//   - The pixel side reads the line memory at each load exactly where vga.v read its plane RAMs: the load's line
//     index counts up as the CRTC address crosses DDR lines, its word comes from the low address bits. The
//     descriptor the generator made is taken over at vga.v's end-of-line event. Banks alternate; the frame's
//     first line is always bank 0 (both sides resynchronize there).
// Disabled (no fetches) while the SVGA scanout is on screen.
module vga_render #(
    parameter LW = 24,                          // DDR3 line address width (16-byte lines)
    parameter [LW-1:0] VGA_LINE = 24'h900000    // VGA memory base: DDR3 byte 0x09000000 (same as vga_core)
)(
    // ---- registers (clk domain, from vga_core)
    input               seq_8dot,
    input               seq_dotdiv,
    input               seq_blank,
    input       [7:0]   crtc_htotal,
    input       [7:0]   crtc_hde,
    input       [7:0]   crtc_hbs,
    input       [5:0]   crtc_hbe,
    input       [7:0]   crtc_hrs,
    input       [1:0]   crtc_hskew,
    input       [4:0]   crtc_hre,
    input       [9:0]   crtc_vtotal,
    input       [9:0]   crtc_vrs,
    input       [3:0]   crtc_vre,
    input       [9:0]   crtc_vde,
    input       [47:0]  pos,                    // picture position (ASVGA 22h-20h, clk, quasi-static): { 480-line,
                                                // 400-line graphics, 9-dot text } x { V lines down, H pixels right }
    input       [9:0]   crtc_vbs,
    input       [7:0]   crtc_vbe,
    input               crtc_dscan,
    input       [4:0]   crtc_preset,
    input       [4:0]   crtc_rowmax,
    input       [4:0]   crtc_uline,
    input               crtc_curoff,
    input       [4:0]   crtc_curstart,
    input       [4:0]   crtc_curend,
    input       [1:0]   crtc_curskew,
    input       [15:0]  crtc_start,
    input       [1:0]   crtc_bpan,
    input       [7:0]   crtc_offset,
    input       [15:0]  crtc_curaddr,
    input               crtc_dword,
    input               crtc_byte,
    input               crtc_bit0,
    input               crtc_bit13,
    input               crtc_bit14,
    input               crtc_syncen,
    input       [9:0]   crtc_lcmp,
    input       [1:0]   gc_shift,
    input               at_8bit,
    input               at_b54en,
    input       [1:0]   at_b76,
    input       [1:0]   at_b54,
    input               at_panlc,
    input       [3:0]   at_pan,
    input               at_blink,
    input               at_9same,
    input               at_gfx,
    input       [7:0]   at_overscan,
    input       [3:0]   at_mask,
    input               at_venable,
    output      [3:0]   at_pal_ra,              // attribute palette (vga_core's LUT RAM)
    input       [5:0]   at_pal_q,
    input               misc_vpol,
    input               misc_hpol,
    input               font_same,

    // ---- font / DAC (vga_core's RAMs, read on clk_px)
    output      [13:0]  font_ra,
    input       [7:0]   font_q,
    output      [7:0]   pal_ra,
    input       [17:0]  pal_q,

    input               svga_active,            // the SVGA scanout is shown (any domain)

    // ---- DDR3 scanout port (ui_clk)
    input               ui_clk,
    input               ui_rst,
    output reg          sc_req,
    output     [LW-1:0] sc_line,
    input               sc_ack,
    input               sc_data_valid,
    input      [127:0]  sc_data,

    // ---- video (clk_px)
    input               clk_px,
    input               rst_px_n,
    output              hs,
    output              vs,
    output              blank_n,
    output      [7:0]   r,
    output      [7:0]   g,
    output      [7:0]   b,
    output reg          st_vretrace,            // input status 1 bit 3
    output reg          st_blank,               // input status 1 bit 0
    output reg  [15:0]  dbg_late                // (clk_px) lines whose words were not all fetched in time
);

wire clk_26 = clk_px;
wire rst_n  = rst_px_n;

(* ASYNC_REG = "TRUE" *) reg [1:0] sva_s;
always @(posedge clk_px) sva_s <= { sva_s[0], svga_active };
wire fetch_en = !sva_s[1];

// vga.v's address modes: CRTC address -> VGA address
function [15:0] vmap(input [15:0] ma, input [4:0] row, input dw, input by, input b0, input b13, input b14);
    reg [15:0] s1;
    begin
        s1 = dw ? { ma[13:0], ma[15:14] } : by ? ma : b0 ? { ma[14:0], ma[15] } : { ma[14:0], ma[13] };
        vmap = { s1[15], b14 ? s1[14] : row[1], b13 ? s1[13] : row[0], s1[12:0] };
    end
endfunction

// ================================================================ counters (vga.v)
reg [3:0] dot_cnt;
reg [7:0] horiz_cnt;
reg [9:0] vert_cnt;
reg       dot_cnt_div;
wire dot_cnt_enable     = ~(seq_dotdiv) || dot_cnt_div;
wire character_last_dot = dot_cnt_enable && ((dot_cnt == 4'd8 && ~(seq_8dot)) || (dot_cnt == 4'd7 && seq_8dot));
wire line_last_dot      = horiz_cnt == crtc_htotal + 8'd4 && character_last_dot;
wire screen_last_dot    = vert_cnt == crtc_vtotal - 10'd1 && line_last_dot;

always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) dot_cnt_div <= 1'b0; else dot_cnt_div <= ~(dot_cnt_div);
end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                             dot_cnt <= 4'd0;
    else if (dot_cnt_enable && character_last_dot) dot_cnt <= 4'd0;
    else if (dot_cnt_enable)                       dot_cnt <= dot_cnt + 4'd1;
end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)           horiz_cnt <= 8'd0;
    else if (line_last_dot)      horiz_cnt <= 8'd0;
    else if (character_last_dot) horiz_cnt <= horiz_cnt + 8'd1;
end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)        vert_cnt <= 10'd0;
    else if (screen_last_dot) vert_cnt <= 10'd0;
    else if (line_last_dot)   vert_cnt <= vert_cnt + 10'd1;
end

wire dot_memory_load =
    (   (seq_8dot    && ~(seq_dotdiv) && dot_cnt_enable    && dot_cnt == 4'd3) ||
        (seq_8dot    && seq_dotdiv    && ~(dot_cnt_enable) && dot_cnt == 4'd6) ||
        (~(seq_8dot) && ~(seq_dotdiv) && dot_cnt_enable    && dot_cnt == 4'd4) ||
        (~(seq_8dot) && seq_dotdiv    && ~(dot_cnt_enable) && dot_cnt == 4'd7)
    ) &&
    (   (vert_cnt == crtc_vtotal - 10'd1 && horiz_cnt >= crtc_htotal + 8'd3) ||
        (vert_cnt < crtc_vde && (horiz_cnt <= crtc_hde - 8'd2 || horiz_cnt >= crtc_htotal + 8'd3)) ||
        (vert_cnt == crtc_vde && horiz_cnt <= crtc_hde - 8'd2)
    );
wire dot_memory_load_first_in_frame = dot_memory_load && vert_cnt == crtc_vtotal - 10'd1 && horiz_cnt == crtc_htotal + 8'd3;
wire dot_memory_load_first_in_line  = dot_memory_load && horiz_cnt == crtc_htotal + 8'd3;

// ================================================================ descriptor generator (one line ahead)
// Trigger: once per line, at the end of character hde (after the line's last load at hde-2).
reg  gen_seen;                                  // fired in this line
wire gen_go = character_last_dot && horiz_cnt == crtc_hde && !gen_seen;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)     gen_seen <= 1'b0;
    else if (line_last_dot) gen_seen <= 1'b0;
    else if (gen_go)        gen_seen <= 1'b1;
end
// u: the line whose end-of-line event is worked out now (the next one)
wire [9:0] gu      = (vert_cnt == crtc_vtotal - 10'd1) ? 10'd0 : vert_cnt + 10'd1;
wire       g_frame = gu == crtc_vtotal - 10'd1;
wire       g_line  = g_frame || gu < crtc_vde;
wire       g_match = g_line && ((crtc_lcmp > 10'd0 && gu == crtc_lcmp - 10'd1) || (crtc_lcmp == 10'd0 && gu == crtc_vtotal - 10'd1));

reg [15:0] g_start;                             // vga.v memory_start_line
reg [4:0]  g_row;                               // memory_row_scan_reg
reg        g_dbl;                               // memory_row_scan_double
reg [3:0]  g_pan;                               // memory_panning_reg
reg        g_bank;                              // bank of the last descriptor

wire [15:0] g_addr =
    g_match                                  ? 16'd0 :
    g_frame                                  ? crtc_start + { 14'd0, crtc_bpan } :
    g_dbl                                    ? g_start :
    (g_row < crtc_rowmax)                    ? g_start :
                                               g_start + { 7'd0, crtc_offset[7:0], 1'b0 };
wire [4:0] g_rown =
    g_match                                  ? 5'd0 :
    (g_frame && crtc_preset <= crtc_rowmax)  ? crtc_preset :
    g_frame                                  ? 5'd0 :
    g_dbl                                    ? g_row :
    (g_row == crtc_rowmax)                   ? 5'd0 :
                                               g_row + 5'd1;
wire       g_nbank = g_frame ? 1'b0 : ~g_bank;

// descriptors by bank, for the pixel side
reg [15:0] d_addr [0:1];
reg [4:0]  d_row  [0:1];
reg [3:0]  d_pan  [0:1];
// to the DMA side
reg        dq_tgl;
reg        dq_bank;
reg [15:0] dq_addr;
reg [4:0]  dq_row;

always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin
        g_start <= 16'd0; g_row <= 5'd0; g_dbl <= 1'b0; g_pan <= 4'd0; g_bank <= 1'b0; dq_tgl <= 1'b0;
    end else if (gen_go && g_line) begin
        g_start <= g_addr;
        g_row   <= g_rown;
        g_bank  <= g_nbank;
        if (crtc_dscan && (g_frame || g_match)) g_dbl <= 1'b1;
        else if (crtc_dscan)                    g_dbl <= ~g_dbl;
        else                                    g_dbl <= 1'b0;
        if (g_match && at_panlc) g_pan <= 4'd0;
        else if (g_frame)        g_pan <= at_pan;
        d_addr[g_nbank] <= g_addr;
        d_row[g_nbank]  <= g_rown;
        d_pan[g_nbank]  <= (g_match && at_panlc) ? 4'd0 : g_frame ? at_pan : g_pan;
        if (fetch_en) begin
            dq_bank <= g_nbank; dq_addr <= g_addr; dq_row <= g_rown;
            dq_tgl  <= ~dq_tgl;
        end
    end
end

// ================================================================ pixel side: the current line
reg        p_bank;
reg [4:0]  memory_row_scan_reg;
reg [3:0]  memory_panning_reg;
reg [15:0] memory_address_reg;
reg [15:0] memory_address_reg_final;
reg [6:0]  p_li;                                // line-memory index of the load being read
reg [1:0]  p_w;                                 // word of the load being read
wire       p_nbank = dot_memory_load_first_in_frame ? 1'b0 : ~p_bank;
wire       b_now   = dot_memory_load_first_in_line ? p_nbank : p_bank;
wire [15:0] memory_address = dot_memory_load_first_in_line ? d_addr[p_nbank] : memory_address_reg + 16'd1;

always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin
        p_bank <= 1'b0; memory_row_scan_reg <= 5'd0; memory_panning_reg <= 4'd0; memory_address_reg <= 16'd0;
        memory_address_reg_final <= 16'd0; p_li <= 7'd0; p_w <= 2'd0;
    end else if (dot_memory_load) begin
        p_w  <= w_now;
        p_li <= li_now;
        memory_address_reg       <= memory_address;
        memory_address_reg_final <= memory_address;
        if (dot_memory_load_first_in_line) begin
            p_bank              <= p_nbank;
            memory_row_scan_reg <= d_row[p_nbank];
            memory_panning_reg  <= d_pan[p_nbank];
        end
    end
end

// line memory: 2 banks x 128 DDR lines (16 bytes) in block RAM, written on ui_clk by the DMA side. A scan
// line's loads use a contiguous run of DDR lines (every address mode steps through VGA addresses in order), so
// the line of load k sits at (its DDR line - the first load's DDR line).
(* ram_style = "block" *) reg [127:0] lmem [0:255];
reg  [127:0] lm_q;
// The word of a load inside its DDR line, and whether it starts a new line, follow from the CRTC address and the
// address mode (vmap's low bits; bits 13 / 14 replaced by the row scan do not move the line): double word - every
// load is a new line, word 0..3 = address bits 15:14; word mode - a new line when address bit 0 is 0 (word =
// { bit 0, bit 15 or 13 }); byte mode - when bits 1:0 are 0 (word = bits 1:0).
wire [1:0]  w_now   = crtc_dword ? memory_address[15:14] :
                      crtc_byte  ? memory_address[1:0] :
                                   { memory_address[0], crtc_bit0 ? memory_address[15] : memory_address[13] };
wire        nl_now  = crtc_dword || (crtc_byte ? memory_address[1:0] == 2'd0 : !memory_address[0]);
wire [6:0]  li_now  = dot_memory_load_first_in_line ? 7'd0 : p_li + { 6'd0, nl_now };
always @(posedge clk_26) if (dot_memory_load) lm_q <= lmem[{ b_now, li_now }];
wire [31:0] lb_q = lm_q[p_w*32 +: 32];
wire [7:0] plane_ram0_q = lb_q[7:0];
wire [7:0] plane_ram1_q = lb_q[15:8];
wire [7:0] plane_ram2_q = lb_q[23:16];
wire [7:0] plane_ram3_q = lb_q[31:24];

reg memory_load_step_a, memory_load_step_b;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin memory_load_step_a <= 1'b0; memory_load_step_b <= 1'b0; end
    else begin memory_load_step_a <= dot_memory_load; memory_load_step_b <= memory_load_step_a; end
end

// font: { slot, character, row } read in step a, the byte is there in step b (as vga.v's plane 2 port)
assign font_ra = { !font_same && !plane_ram1_q[3], plane_ram0_q, memory_row_scan_reg };

// ================================================================ pixel pipeline (vga.v)
reg [7:0] plane_ram0, plane_ram1, plane_ram2, plane_ram3;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin plane_ram0 <= 8'd0; plane_ram1 <= 8'd0; plane_ram2 <= 8'd0; plane_ram3 <= 8'd0; end
    else if (memory_load_step_a) begin
        plane_ram0 <= plane_ram0_q; plane_ram1 <= plane_ram1_q; plane_ram2 <= plane_ram2_q; plane_ram3 <= plane_ram3_q;
    end
end

reg [5:0] plane_shift_cnt;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                plane_shift_cnt <= 6'd0;
    else if (memory_load_step_b)      plane_shift_cnt <= 6'd1;
    else if (plane_shift_cnt == 6'd34) plane_shift_cnt <= 6'd0;
    else if (plane_shift_cnt != 6'd0) plane_shift_cnt <= plane_shift_cnt + 6'd1;
end
wire plane_shift_enable =
    (~(seq_dotdiv) && plane_shift_cnt >= 6'd1) ||
    (  seq_dotdiv  && plane_shift_cnt >= 6'd1 && plane_shift_cnt[0]);
wire plane_shift_9dot =
    ~(seq_8dot) && plane_shift_enable &&
    (~(seq_dotdiv) && plane_shift_cnt == 6'd9) ||
    (  seq_dotdiv  && plane_shift_cnt == 6'd17);

wire [7:0] plane_shift_value0 =
    (gc_shift == 2'b00) ? plane_ram0 :
    (gc_shift == 2'b01) ? { plane_ram0[6],plane_ram0[4],plane_ram0[2],plane_ram0[0], plane_ram1[6],plane_ram1[4],plane_ram1[2],plane_ram1[0] } :
                          { plane_ram0[4],plane_ram0[0],plane_ram1[4],plane_ram1[0], plane_ram2[4],plane_ram2[0],plane_ram3[4],plane_ram3[0] };
wire [7:0] plane_shift_value1 =
    (gc_shift == 2'b00) ? plane_ram1 :
    (gc_shift == 2'b01) ? { plane_ram0[7],plane_ram0[5],plane_ram0[3],plane_ram0[1], plane_ram1[7],plane_ram1[5],plane_ram1[3],plane_ram1[1] } :
                          { plane_ram0[5],plane_ram0[1],plane_ram1[5],plane_ram1[1], plane_ram2[5],plane_ram2[1],plane_ram3[5],plane_ram3[1] };
wire [7:0] plane_shift_value2 =
    (gc_shift == 2'b00) ? plane_ram2 :
    (gc_shift == 2'b01) ? { plane_ram2[6],plane_ram2[4],plane_ram2[2],plane_ram2[0], plane_ram3[6],plane_ram3[4],plane_ram3[2],plane_ram3[0] } :
                          { plane_ram0[6],plane_ram0[2],plane_ram1[6],plane_ram1[2], plane_ram2[6],plane_ram2[2],plane_ram3[6],plane_ram3[2] };
wire [7:0] plane_shift_value3 =
    (gc_shift == 2'b00) ? plane_ram3 :
    (gc_shift == 2'b01) ? { plane_ram2[7],plane_ram2[5],plane_ram2[3],plane_ram2[1], plane_ram3[7],plane_ram3[5],plane_ram3[3],plane_ram3[1] } :
                          { plane_ram0[7],plane_ram0[3],plane_ram1[7],plane_ram1[3], plane_ram2[7],plane_ram2[3],plane_ram3[7],plane_ram3[3] };

reg [7:0] plane_shift0, plane_shift1, plane_shift2, plane_shift3;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin plane_shift0 <= 8'd0; plane_shift1 <= 8'd0; plane_shift2 <= 8'd0; plane_shift3 <= 8'd0; end
    else if (memory_load_step_b) begin
        plane_shift0 <= plane_shift_value0; plane_shift1 <= plane_shift_value1;
        plane_shift2 <= plane_shift_value2; plane_shift3 <= plane_shift_value3;
    end else if (plane_shift_enable) begin
        plane_shift0 <= { plane_shift0[6:0], 1'b0 }; plane_shift1 <= { plane_shift1[6:0], 1'b0 };
        plane_shift2 <= { plane_shift2[6:0], 1'b0 }; plane_shift3 <= { plane_shift3[6:0], 1'b0 };
    end
end

// text
wire blink_txt_value, blink_cursor_value;
wire txt_blink_enabled = at_blink && plane_ram1[7] && blink_txt_value;
wire txt_underline_enable = plane_ram1[2:0] == 3'b001 && plane_ram1[6:4] == 3'b000 && crtc_uline > 5'd0 &&
                            crtc_uline - 5'd1 == memory_row_scan_reg;
wire txt_cursor_enable =
    ~(crtc_curoff) &&
    blink_cursor_value &&
    memory_address_reg_final == crtc_curaddr + { 14'd0, crtc_curskew } &&
    memory_row_scan_reg >= crtc_curstart &&
    memory_row_scan_reg <= crtc_curend &&
    crtc_curstart <= crtc_curend;
wire [7:0] plane_txt_shift_value =
    (txt_blink_enabled)    ? 8'd0 :
    (txt_underline_enable) ? 8'hFF :
    (txt_cursor_enable)    ? 8'hFF :
                             font_q;
reg [7:0] plane_txt_shift;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)           plane_txt_shift <= 8'd0;
    else if (memory_load_step_b) plane_txt_shift <= plane_txt_shift_value;
    else if (plane_shift_enable) plane_txt_shift <= { plane_txt_shift[6:0], 1'b0 };
end
reg [3:0] txt_foreground, txt_background;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin txt_foreground <= 4'd0; txt_background <= 4'd0; end
    else if (memory_load_step_b) begin
        txt_foreground <= plane_ram1[3:0];
        txt_background <= (at_blink) ? { 1'b0, plane_ram1[6:4] } : plane_ram1[7:4];
    end
end
wire txt_line_graphic_char = plane_ram0 >= 8'hB0 && plane_ram0 <= 8'hDF;

reg [3:0] pel_input_last;
reg       pel_line_graphic_char;
reg [3:0] pel_background;
wire [3:0] pel_input =
    (plane_shift_9dot && at_9same && pel_line_graphic_char) ? pel_input_last :
    (plane_shift_9dot)                                      ? pel_background :
    (at_gfx)             ? { plane_shift3[7], plane_shift2[7], plane_shift1[7], plane_shift0[7] } :
    (plane_txt_shift[7]) ? txt_foreground :
                           txt_background;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin pel_input_last <= 4'd0; pel_line_graphic_char <= 1'b0; pel_background <= 4'd0; end
    else if (plane_shift_enable) begin
        pel_input_last        <= pel_input;
        pel_line_graphic_char <= txt_line_graphic_char;
        pel_background        <= txt_background;
    end
end

wire [3:0] pel_after_enable = at_mask & pel_input;
wire [3:0] pel_after_blink =
    (at_gfx && at_blink && blink_txt_value) ? { 1'b1, pel_after_enable[2:0] } :
    (at_gfx && at_blink)                    ? pel_after_enable ^ 4'b1000 :
                                              pel_after_enable;
reg [35:0] pel_shift_reg;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)           pel_shift_reg <= 36'd0;
    else if (plane_shift_enable) pel_shift_reg <= { pel_after_blink, pel_shift_reg[35:4] };
end
wire [7:0] pel_after_panning =
    (memory_panning_reg == 4'd0) ? pel_shift_reg[11:4] :
    (memory_panning_reg == 4'd1) ? pel_shift_reg[15:8] :
    (memory_panning_reg == 4'd2) ? pel_shift_reg[19:12] :
    (memory_panning_reg == 4'd3) ? pel_shift_reg[23:16] :
    (memory_panning_reg == 4'd4) ? pel_shift_reg[27:20] :
    (memory_panning_reg == 4'd5) ? pel_shift_reg[31:24] :
    (memory_panning_reg == 4'd6) ? pel_shift_reg[35:28] :
    (memory_panning_reg == 4'd7) ? { 4'd0, pel_shift_reg[35:32] } :
                                   pel_shift_reg[7:0];

reg plane_shift_enable_last;
always @(posedge clk_26 or negedge rst_n) begin if (rst_n == 1'b0) plane_shift_enable_last <= 1'b0; else plane_shift_enable_last <= plane_shift_enable; end
reg pel_color_8bit_cnt;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                                              pel_color_8bit_cnt <= 1'b0;
    else if (plane_shift_enable && plane_shift_enable_last == 1'b0) pel_color_8bit_cnt <= 1'b1;
    else                                                            pel_color_8bit_cnt <= ~pel_color_8bit_cnt;
end
reg [7:0] pel_color_8bit_buffer;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                  pel_color_8bit_buffer <= 8'd0;
    else if (pel_color_8bit_cnt == 1'b0) pel_color_8bit_buffer <= pel_after_panning;
end

// attribute palette (registers in vga_core; read with vga.v's RAM latency)
reg [5:0] pel_palette;
assign at_pal_ra = pel_after_panning[3:0];
always @(posedge clk_26) pel_palette <= at_pal_q;
wire [7:0] pel_palette_index = { at_b76, (at_b54en) ? at_b54 : pel_palette[5:4], pel_palette[3:0] };

wire vgaprep_overscan;
wire [7:0] pel_index =
    (vgaprep_overscan)  ? at_overscan :
    (~(at_venable))     ? 8'h00 :
    (at_8bit)           ? { pel_color_8bit_buffer[3:0], pel_color_8bit_buffer[7:4] } :
                          pel_palette_index;
assign pal_ra = pel_index;
wire [17:0] dac_color = pal_q;

// ================================================================ blanking, sync, blink (vga.v)
reg vgareg0_horiz_sync, vgareg1_horiz_sync, vgareg0_vert_sync, vgareg1_vert_sync;
wire vgaprep_vert_sync =
    vert_cnt == crtc_vrs ||
    (vert_cnt > crtc_vrs && vgareg0_vert_sync == ~(misc_vpol) && vert_cnt[3:0] != crtc_vre);
// the output's vertical sync: as above, shifted earlier by the position's V lines (the picture moves down); the
// status bit (st_vretrace) and the blink keep the CRTC's own
wire signed [7:0] pos_v;
wire [9:0] vrs_o = crtc_vrs - { { 2{ pos_v[7] } }, pos_v };
wire [3:0] vre_o = crtc_vre - pos_v[3:0];
reg  vso_q;
wire vso_now = vert_cnt == vrs_o || (vso_q && vert_cnt[3:0] != vre_o);
reg  vgareg0_vs_o, vgareg1_vs_o;
wire vgaprep_horiz_sync =
    horiz_cnt == (crtc_hrs + { 6'd0, crtc_hskew }) ||
    (horiz_cnt > (crtc_hrs + { 6'd0, crtc_hskew }) && vgareg0_horiz_sync == ~(misc_hpol) && horiz_cnt[4:0] != crtc_hre);

reg host_io_vertical_retrace_last;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) host_io_vertical_retrace_last <= 1'b0; else host_io_vertical_retrace_last <= vgaprep_vert_sync;
end
reg [5:0] blink_cnt;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) blink_cnt <= 6'd0;
    else if (host_io_vertical_retrace_last == 1'b1 && vgaprep_vert_sync == 1'b0) blink_cnt <= blink_cnt + 6'd1;
end
assign blink_txt_value    = blink_cnt[5];
assign blink_cursor_value = blink_cnt[4];

reg vgaprep_horiz_blank, vgaprep_vert_blank;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                                                         vgaprep_horiz_blank <= 1'b0;
    else if (horiz_cnt == crtc_hbs)                                            vgaprep_horiz_blank <= 1'b1;
    else if (horiz_cnt > crtc_hbs && horiz_cnt[5:0] == crtc_hbe)               vgaprep_horiz_blank <= 1'b0;
end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0)                                                         vgaprep_vert_blank <= 1'b0;
    else if (vert_cnt == crtc_vbs)                                             vgaprep_vert_blank <= 1'b1;
    else if (vert_cnt > crtc_vbs && vert_cnt[7:0] == crtc_vbe)                 vgaprep_vert_blank <= 1'b0;
end
wire vgaprep_blank =
    seq_blank ||
    horiz_cnt == crtc_hbs || (horiz_cnt > crtc_hbs && vgaprep_horiz_blank && horiz_cnt[5:0] != crtc_hbe) ||
    (horiz_cnt >= crtc_hbs && vert_cnt + 10'd1 == crtc_vbs) ||
    ((~(vgaprep_vert_blank) || (vert_cnt[7:0] + 8'd1 != crtc_vbe) || horiz_cnt < crtc_hbs) &&
        (vert_cnt == crtc_vbs || (vert_cnt > crtc_vbs && vgaprep_vert_blank && vert_cnt[7:0] != crtc_vbe)));
assign vgaprep_overscan =
    (horiz_cnt > crtc_hde  && ~(line_last_dot)) ||
    (horiz_cnt == crtc_hde && character_last_dot) ||
    (vert_cnt > crtc_vde   && ~(screen_last_dot)) ||
    (vert_cnt == crtc_vde  && line_last_dot);

reg vgareg_blank_n;
always @(posedge clk_26 or negedge rst_n) begin if (rst_n == 1'b0) vgareg_blank_n <= 1'b0; else vgareg_blank_n <= ~(vgaprep_blank); end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin vgareg0_horiz_sync <= 1'b0; vgareg1_horiz_sync <= 1'b0; vgareg0_vert_sync <= 1'b0; vgareg1_vert_sync <= 1'b0; end
    else begin
        vgareg0_horiz_sync <= (vgaprep_horiz_sync && crtc_syncen) ? ~(misc_hpol) : misc_hpol;
        vgareg1_horiz_sync <= vgareg0_horiz_sync;
        vgareg0_vert_sync  <= (vgaprep_vert_sync && crtc_syncen) ? ~(misc_vpol) : misc_vpol;
        vgareg1_vert_sync  <= vgareg0_vert_sync;
    end
end
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin vso_q <= 1'b0; vgareg0_vs_o <= 1'b0; vgareg1_vs_o <= 1'b0; end
    else begin
        vso_q        <= vso_now;
        vgareg0_vs_o <= (vso_now && crtc_syncen) ? ~(misc_vpol) : misc_vpol;
        vgareg1_vs_o <= vgareg0_vs_o;
    end
end
reg [7:0] vgareg_r, vgareg_g, vgareg_b;
always @(posedge clk_26 or negedge rst_n) begin
    if (rst_n == 1'b0) begin vgareg_r <= 8'd0; vgareg_g <= 8'd0; vgareg_b <= 8'd0; end
    else begin
        vgareg_r <= { dac_color[17:12], 2'b0 };
        vgareg_g <= { dac_color[11:6],  2'b0 };
        vgareg_b <= { dac_color[5:0],   2'b0 };
    end
end
// Picture position: the CRTC's sync registers count ahead of the pixels - a VGA's pixels come out 2 (8-dot) / 3 (9-dot)
// characters after its counters, which is what makes the BIOS's retrace starts (54h / 55h) the standard front
// porches: 640x480 sync at 656, 720x400 at 738. Here pixels and sync leave the counters together, so the picture is
// delayed behind them (shift-register LUTs). Without it DOS graphics stood 16 pixels left of Windows' 640x480 (the
// SVGA scanout) in the same monitor mode, text 27 pixels: the monitor wanted "auto-adjust" at every switch (#43).
// (blank_n is one clock ahead of the pixels: it gets one more.)
// The position's H (BIOS Setup, for capture adapters) adds to the delay: + moves the picture right. The groups:
// 9-dot text, 8-dot with fewer than 440 lines (the 400-line graphics modes), 8-dot 480-line.
localparam [4:0] PD8 = 5'd16, PD9 = 5'd27;
reg  [1:0]  pd_s;
always @(posedge clk_26) pd_s <= { pd_s[0], seq_8dot };
reg  [15:0] pos_c;
always @(posedge clk_26) pos_c <= !pd_s[1] ? pos[15:0] : (crtc_vde >= 10'd440) ? pos[47:32] : pos[31:16];
wire signed [7:0] pos_h = pos_c[7:0];
assign pos_v = pos_c[15:8];
wire signed [8:0] pd_t = (pd_s[1] ? 9'sd15 : 9'sd26) + { pos_h[7], pos_h };
wire [5:0]  pd_n = pd_t < 9'sd0 ? 6'd0 : pd_t > 9'sd63 ? 6'd63 : pd_t[5:0];
(* shreg_extract = "yes" *) reg [63:0] pd_sr [0:18];
integer pdi;
reg         vgareg_blank_q;
wire [18:0] pd_in = { vgareg_blank_q, vgareg_r[7:2], vgareg_g[7:2], vgareg_b[7:2] };
always @(posedge clk_26) begin
    vgareg_blank_q <= vgareg_blank_n;
    for (pdi = 0; pdi < 19; pdi = pdi + 1) pd_sr[pdi] <= { pd_sr[pdi][62:0], pd_in[pdi] };
end
wire [18:0] pd_out;
genvar pdg;
generate for (pdg = 0; pdg < 19; pdg = pdg + 1) begin : g_pd assign pd_out[pdg] = pd_sr[pdg][pd_n]; end endgenerate
assign blank_n = pd_out[18];
assign hs = vgareg1_horiz_sync;
assign vs = vgareg1_vs_o;
assign r = { pd_out[17:12], 2'b00 };
assign g = { pd_out[11:6],  2'b00 };
assign b = { pd_out[5:0],   2'b00 };

always @(posedge clk_26) begin
    st_vretrace <= vgaprep_vert_sync;
    st_blank    <= vgaprep_blank;
end

// ================================================================ DMA side (ui_clk)
// descriptor from the pixel side
(* ASYNC_REG = "TRUE" *) reg [2:0] dq_s;
reg        dq_seen;
reg        pend, busy;
reg        pd_bank, cd_bank;
reg [15:0] pd_addr;
reg [4:0]  pd_row;
reg [6:0]  nw_u;                                // last load index of a line (hde, at most 127)
always @(posedge ui_clk) begin
    dq_s <= { dq_s[1:0], dq_tgl };
    nw_u <= (crtc_hde > 8'd127) ? 7'd127 : crtc_hde[6:0];
end


// Lines: the run of DDR lines from the first load's (at most 128; a scan line that wraps through an address-mode
// boundary - the CRTC address crossing bit 13 / 15 in word mode - shows garbage).
wire [15:0] va_first = vmap(pd_addr,                    pd_row, crtc_dword, crtc_byte, crtc_bit0, crtc_bit13, crtc_bit14);
// lines - 1: loads 0..nw from CRTC address a: double word nw; word (nw + a[0]) / 2; byte (nw + a[1:0]) / 4
wire [7:0]  l_sum    = { 1'b0, nw_u } + (crtc_dword ? 8'd0 : crtc_byte ? { 6'd0, pd_addr[1:0] } : { 7'd0, pd_addr[0] });
wire [6:0]  l_span   = crtc_dword ? nw_u : crtc_byte ? { 2'd0, l_sum[6:2] } : l_sum[7:1];
reg  [13:0] q_line;                             // next DDR line (relative) to request (held while sc_req)
assign sc_line = VGA_LINE + { {(LW-14){1'b0}}, q_line };
reg  [6:0]  q_last, q_n, r_n;                   // last index; lines requested; lines received
reg         q_done;
always @(posedge ui_clk) if (sc_data_valid && busy) lmem[{ cd_bank, r_n }] <= sc_data;

always @(posedge ui_clk) begin
    if (ui_rst) begin
        dq_seen <= 1'b0; pend <= 1'b0; busy <= 1'b0; sc_req <= 1'b0;
    end else begin
        // new descriptor (the pixel side holds it for a line)
        if (dq_s[2] != dq_seen) begin
            dq_seen <= dq_s[2];
            pend <= 1'b1; pd_bank <= dq_bank; pd_addr <= dq_addr; pd_row <= dq_row;
        end
        if (!busy && pend && !(dq_s[2] != dq_seen)) begin
            // start: the run of DDR lines, worked out from the pending descriptor
            pend <= 1'b0; busy <= 1'b1;
            cd_bank <= pd_bank;
            q_line <= va_first[15:2];
            q_last <= l_span;
            q_n <= 7'd0; r_n <= 7'd0; q_done <= 1'b0;
        end
        // requests, one line at a time
        if (sc_req && sc_ack) begin
            sc_req <= 1'b0;
            q_line <= q_line + 14'd1;
            q_n    <= q_n + 7'd1;
            if (q_n == q_last) q_done <= 1'b1;
        end else if (!sc_req && busy && !q_done && (q_n - r_n) < 7'd32) begin   // <= 32 in flight
            sc_req  <= 1'b1;
        end
        // data, in order
        if (sc_data_valid && busy) begin
            r_n <= r_n + 7'd1;
            if (r_n == q_last) busy <= 1'b0;
        end
    end
end

// debug (simulation only): a line starts whose DMA is still on an older descriptor
always @(posedge clk_26) dbg_late <= 16'd0;
`ifndef SYNTHESIS
(* ASYNC_REG = "TRUE" *) reg [1:0] pend_s;
integer late_n = 0;
always @(posedge clk_26) begin
    pend_s <= { pend_s[0], pend };
    if (dot_memory_load_first_in_line && fetch_en && pend_s[1] && late_n < 8) begin
        late_n = late_n + 1;
        $display("[vga_render] line %0d: fetch late", vert_cnt);
    end
end
`endif

endmodule
