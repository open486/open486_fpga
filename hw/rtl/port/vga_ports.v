// Port sharing for our VGA (OWN_VGA, docs/VGA_OWN.md).
//
// vga_mem_mux (clk): mem_map's DDR3 port (a) and vga_core's DDR3 master (b) into ddr3_bridge's one
// Avalon slave. vga_core cannot sit on avm_dma_arb in front of mem_map: a CPU access to A0000h-BFFFFh holds
// mem_map (and the arbiter) until vga_core answers, and vga_core needs DDR3 to answer - so it joins below
// mem_map. The grant changes only between commands: never inside a write burst, and the bridge takes nothing
// new while a read's data is still coming (it holds waitrequest until the read is answered), so one register
// (rd_b) routes read data. Both waiting: they alternate.
module vga_mem_mux (
    input               clk,
    input               rst_n,

    input       [31:0]  a_address,
    input       [3:0]   a_byteenable,
    input       [2:0]   a_burstcount,
    input               a_read,
    input               a_write,
    input       [31:0]  a_writedata,
    output              a_waitrequest,
    output              a_readdatavalid,
    output              a_own,                  // (line) the outstanding read is a's

    input       [31:0]  b_address,
    input       [3:0]   b_byteenable,
    input       [2:0]   b_burstcount,
    input               b_read,
    input               b_write,
    input       [31:0]  b_writedata,
    output              b_waitrequest,
    output              b_readdatavalid,

    output      [31:0]  s_address,
    output      [3:0]   s_byteenable,
    output      [2:0]   s_burstcount,
    output              s_read,
    output              s_write,
    output      [31:0]  s_writedata,
    input               s_waitrequest,
    input               s_readdatavalid
);

reg        lock;                                // inside a write burst: keep the grant
reg        lock_b;                              // ... for b
reg [2:0]  left;                                // burst beats still to come
reg        last_b;                              // b had the last grant
reg        rd_b;                                // the outstanding read is b's

wire a_req = a_read || a_write;
wire b_req = b_read || b_write;
// (T55) after b's turn a has the next one whether or not it asks (a's request comes late, through the CPU-side
// arbiter: a_req -> gnt_b -> the bridge's address compares -> waitrequest -> back was -0.5 ns at 55 MHz); a turn a
// does not use passes back to b a cycle later (last_b cleared below)
wire gnt_b = lock ? lock_b : (b_req && !last_b);

assign s_address    = gnt_b ? b_address    : a_address;
assign s_byteenable = gnt_b ? b_byteenable : a_byteenable;
assign s_burstcount = gnt_b ? b_burstcount : a_burstcount;
assign s_read       = gnt_b ? b_read       : a_read;
assign s_write      = gnt_b ? b_write      : a_write;
assign s_writedata  = gnt_b ? b_writedata  : a_writedata;
assign a_waitrequest = gnt_b  || s_waitrequest;
assign b_waitrequest = !gnt_b || s_waitrequest;
assign a_readdatavalid = s_readdatavalid && !rd_b;
assign b_readdatavalid = s_readdatavalid &&  rd_b;
assign a_own           = !rd_b;

wire acc = (s_read || s_write) && !s_waitrequest;
always @(posedge clk) begin
    if (!rst_n) begin
        lock <= 1'b0; lock_b <= 1'b0; left <= 3'd0; last_b <= 1'b0; rd_b <= 1'b0;
    end else if (!acc) begin
        if (!lock && !a_req) last_b <= 1'b0;    // (a passed its turn)
    end else begin
        last_b <= gnt_b;
        if (s_read) rd_b <= gnt_b;
        if (s_write) begin
            if (!lock && s_burstcount > 3'd1) begin lock <= 1'b1; lock_b <= gnt_b; left <= s_burstcount - 3'd1; end
            else if (lock) begin left <= left - 3'd1; if (left == 3'd1) lock <= 1'b0; end
        end
    end
end

endmodule

// vga_sc_mux (ui_clk): ddr3_bridge's scanout read port shared by svga_scanout (a, first) and
// vga_render (b). Requests are held until acked; read lines return in request order, so a FIFO of owner tags
// (one bit per read in flight; svga_scanout keeps <= 128 in flight, vga_render <= 8) routes them back.
module vga_sc_mux #(
    parameter LW = 24
)(
    input               clk,
    input               rst,

    input               a_req,
    input      [LW-1:0] a_line,
    output              a_ack,
    output              a_data_valid,

    input               b_req,
    input      [LW-1:0] b_line,
    output              b_ack,
    output              b_data_valid,

    output              s_req,
    output     [LW-1:0] s_line,
    input               s_ack,
    input               s_data_valid
);

assign s_req  = a_req || b_req;
assign s_line = a_req ? a_line : b_line;
assign a_ack  = s_ack && a_req;
assign b_ack  = s_ack && !a_req;

(* ram_style = "distributed" *) reg tag [0:255];   // LUT RAM (RAM256X1D), not 256 flip-flops
reg [7:0]   wr, rd;
wire        tag_rd = tag[rd];
assign a_data_valid = s_data_valid && !tag_rd;
assign b_data_valid = s_data_valid &&  tag_rd;
always @(posedge clk) if (s_ack) tag[wr] <= !a_req;
always @(posedge clk) begin
    if (rst) begin
        wr <= 8'd0; rd <= 8'd0;
    end else begin
        if (s_ack) wr <= wr + 8'd1;
        if (s_data_valid) rd <= rd + 8'd1;
    end
end

endmodule

// vga_own: our VGA, vga_core (CPU side, clk) + vga_render (display, clk_px / ui_clk) - what pc_soc instantiates
// for OWN_VGA in place of vga_bridge + vga.
module vga_own #(
    parameter [31:0] DDR_BASE = 32'h0900_0000,  // VGA memory in DDR3 (256 KB; docs/VGA_OWN.md, log 21 Nov)
    parameter LW = 24
)(
    input               clk,
    input               rst_n,
    input       [31:0]  m_address,
    input       [3:0]   m_byteenable,
    input               m_read,
    input               m_write,
    input       [31:0]  m_writedata,
    input       [2:0]   m_burstcount,
    output              m_waitrequest,
    output              m_readdatavalid,
    output      [31:0]  m_readdata,
    input       [15:0]  i_address,
    input       [3:0]   i_byteenable,
    input               i_read,
    input               i_write,
    input       [31:0]  i_writedata,
    output              i_waitrequest,
    output              i_readdatavalid,
    output      [31:0]  i_readdata,
    output      [31:0]  d_address,
    output      [3:0]   d_byteenable,
    output              d_read,
    output              d_write,
    output      [31:0]  d_writedata,
    output      [2:0]   d_burstcount,
    input               d_waitrequest,
    input               d_readdatavalid,
    input       [31:0]  d_readdata,
    input               ui_clk,
    input               ui_rst,
    output              sc_req,
    output     [LW-1:0] sc_line,
    input               sc_ack,
    input               sc_data_valid,
    input      [127:0]  sc_data,
    input               svga_active,
    input               clk_px,
    input               rst_px_n,
    output              hs,
    output              vs,
    output              blank_n,
    output      [7:0]   r,
    output      [7:0]   g,
    output      [7:0]   b,
    output      [1:0]   clock_select,           // (clk) misc output bits 3:2
    output              graphic_mode,           // (clk) attribute mode control bit 0
    output      [15:0]  dbg_late,
    input       [47:0]  pos                     // picture position (ASVGA 22h-20h, clk)
);
wire          seq_8dot;
wire          seq_dotdiv;
wire          seq_blank;
wire [7:0]    crtc_htotal;
wire [7:0]    crtc_hde;
wire [7:0]    crtc_hbs;
wire [5:0]    crtc_hbe;
wire [7:0]    crtc_hrs;
wire [1:0]    crtc_hskew;
wire [4:0]    crtc_hre;
wire [9:0]    crtc_vtotal;
wire [9:0]    crtc_vrs;
wire [3:0]    crtc_vre;
wire [9:0]    crtc_vde;
wire [9:0]    crtc_vbs;
wire [7:0]    crtc_vbe;
wire          crtc_dscan;
wire [4:0]    crtc_preset;
wire [4:0]    crtc_rowmax;
wire [4:0]    crtc_uline;
wire          crtc_curoff;
wire [4:0]    crtc_curstart;
wire [4:0]    crtc_curend;
wire [1:0]    crtc_curskew;
wire [15:0]   crtc_start;
wire [1:0]    crtc_bpan;
wire [7:0]    crtc_offset;
wire [15:0]   crtc_curaddr;
wire          crtc_dword;
wire          crtc_byte;
wire          crtc_bit0;
wire          crtc_bit13;
wire          crtc_bit14;
wire          crtc_syncen;
wire [9:0]    crtc_lcmp;
wire [1:0]    gc_shift;
wire          at_8bit;
wire          at_b54en;
wire [1:0]    at_b76;
wire [1:0]    at_b54;
wire          at_panlc;
wire [3:0]    at_pan;
wire          at_blink;
wire          at_9same;
wire          at_gfx;
wire [7:0]    at_overscan;
wire [3:0]    at_mask;
wire          at_venable;
wire [3:0]    at_pal_ra;
wire [5:0]    at_pal_q;
wire          misc_vpol;
wire          misc_hpol;
wire [1:0]    misc_clksel;
wire          font_same;
wire [13:0] font_ra;
wire [7:0]  font_q, pal_ra;
wire [17:0] pal_q;
wire        st_vretrace, st_blank;
assign clock_select = misc_clksel;
assign graphic_mode = at_gfx;

vga_core #(.DDR_BASE(DDR_BASE)) core (
    .clk(clk), .rst_n(rst_n),
    .m_address(m_address), .m_byteenable(m_byteenable), .m_read(m_read), .m_write(m_write),
    .m_writedata(m_writedata), .m_burstcount(m_burstcount), .m_waitrequest(m_waitrequest),
    .m_readdatavalid(m_readdatavalid), .m_readdata(m_readdata),
    .i_address(i_address), .i_byteenable(i_byteenable), .i_read(i_read), .i_write(i_write),
    .i_writedata(i_writedata), .i_waitrequest(i_waitrequest), .i_readdatavalid(i_readdatavalid), .i_readdata(i_readdata),
    .d_address(d_address), .d_byteenable(d_byteenable), .d_read(d_read), .d_write(d_write),
    .d_writedata(d_writedata), .d_burstcount(d_burstcount), .d_waitrequest(d_waitrequest),
    .d_readdatavalid(d_readdatavalid), .d_readdata(d_readdata),
    .seq_8dot(seq_8dot),
    .seq_dotdiv(seq_dotdiv),
    .seq_blank(seq_blank),
    .crtc_htotal(crtc_htotal),
    .crtc_hde(crtc_hde),
    .crtc_hbs(crtc_hbs),
    .crtc_hbe(crtc_hbe),
    .crtc_hrs(crtc_hrs),
    .crtc_hskew(crtc_hskew),
    .crtc_hre(crtc_hre),
    .crtc_vtotal(crtc_vtotal),
    .crtc_vrs(crtc_vrs),
    .crtc_vre(crtc_vre),
    .crtc_vde(crtc_vde),
    .crtc_vbs(crtc_vbs),
    .crtc_vbe(crtc_vbe),
    .crtc_dscan(crtc_dscan),
    .crtc_preset(crtc_preset),
    .crtc_rowmax(crtc_rowmax),
    .crtc_uline(crtc_uline),
    .crtc_curoff(crtc_curoff),
    .crtc_curstart(crtc_curstart),
    .crtc_curend(crtc_curend),
    .crtc_curskew(crtc_curskew),
    .crtc_start(crtc_start),
    .crtc_bpan(crtc_bpan),
    .crtc_offset(crtc_offset),
    .crtc_curaddr(crtc_curaddr),
    .crtc_dword(crtc_dword),
    .crtc_byte(crtc_byte),
    .crtc_bit0(crtc_bit0),
    .crtc_bit13(crtc_bit13),
    .crtc_bit14(crtc_bit14),
    .crtc_syncen(crtc_syncen),
    .crtc_lcmp(crtc_lcmp),
    .gc_shift(gc_shift),
    .at_8bit(at_8bit),
    .at_b54en(at_b54en),
    .at_b76(at_b76),
    .at_b54(at_b54),
    .at_panlc(at_panlc),
    .at_pan(at_pan),
    .at_blink(at_blink),
    .at_9same(at_9same),
    .at_gfx(at_gfx),
    .at_overscan(at_overscan),
    .at_mask(at_mask),
    .at_venable(at_venable),
    .at_pal_ra(at_pal_ra), .at_pal_q(at_pal_q),
    .misc_vpol(misc_vpol),
    .misc_hpol(misc_hpol),
    .misc_clksel(misc_clksel),
    .font_same(font_same),
    .clk_px(clk_px), .font_ra(font_ra), .font_q(font_q), .pal_ra(pal_ra), .pal_q(pal_q),
    .st_vretrace(st_vretrace), .st_blank(st_blank)
);

vga_render #(.LW(LW), .VGA_LINE(DDR_BASE[LW+3:4])) render (
    .pos(pos),
    .seq_8dot(seq_8dot),
    .seq_dotdiv(seq_dotdiv),
    .seq_blank(seq_blank),
    .crtc_htotal(crtc_htotal),
    .crtc_hde(crtc_hde),
    .crtc_hbs(crtc_hbs),
    .crtc_hbe(crtc_hbe),
    .crtc_hrs(crtc_hrs),
    .crtc_hskew(crtc_hskew),
    .crtc_hre(crtc_hre),
    .crtc_vtotal(crtc_vtotal),
    .crtc_vrs(crtc_vrs),
    .crtc_vre(crtc_vre),
    .crtc_vde(crtc_vde),
    .crtc_vbs(crtc_vbs),
    .crtc_vbe(crtc_vbe),
    .crtc_dscan(crtc_dscan),
    .crtc_preset(crtc_preset),
    .crtc_rowmax(crtc_rowmax),
    .crtc_uline(crtc_uline),
    .crtc_curoff(crtc_curoff),
    .crtc_curstart(crtc_curstart),
    .crtc_curend(crtc_curend),
    .crtc_curskew(crtc_curskew),
    .crtc_start(crtc_start),
    .crtc_bpan(crtc_bpan),
    .crtc_offset(crtc_offset),
    .crtc_curaddr(crtc_curaddr),
    .crtc_dword(crtc_dword),
    .crtc_byte(crtc_byte),
    .crtc_bit0(crtc_bit0),
    .crtc_bit13(crtc_bit13),
    .crtc_bit14(crtc_bit14),
    .crtc_syncen(crtc_syncen),
    .crtc_lcmp(crtc_lcmp),
    .gc_shift(gc_shift),
    .at_8bit(at_8bit),
    .at_b54en(at_b54en),
    .at_b76(at_b76),
    .at_b54(at_b54),
    .at_panlc(at_panlc),
    .at_pan(at_pan),
    .at_blink(at_blink),
    .at_9same(at_9same),
    .at_gfx(at_gfx),
    .at_overscan(at_overscan),
    .at_mask(at_mask),
    .at_venable(at_venable),
    .at_pal_ra(at_pal_ra), .at_pal_q(at_pal_q),
    .misc_vpol(misc_vpol),
    .misc_hpol(misc_hpol),
    .font_same(font_same),
    .font_ra(font_ra), .font_q(font_q), .pal_ra(pal_ra), .pal_q(pal_q),
    .svga_active(svga_active),
    .ui_clk(ui_clk), .ui_rst(ui_rst),
    .sc_req(sc_req), .sc_line(sc_line), .sc_ack(sc_ack), .sc_data_valid(sc_data_valid), .sc_data(sc_data),
    .clk_px(clk_px), .rst_px_n(rst_px_n),
    .hs(hs), .vs(vs), .blank_n(blank_n), .r(r), .g(g), .b(b),
    .st_vretrace(st_vretrace), .st_blank(st_blank), .dbg_late(dbg_late)
);

endmodule
