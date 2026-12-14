// ASVGA (Arty SVGA): the display mode registers for the linear-framebuffer graphics modes our Windows driver
// (drivers/win95) uses.
//
//   I/O 0x01CE  index (16-bit)          I/O 0x01CF  data (16-bit)
// The CPU's I/O bus carries dword addresses + byte enables, so a word access to 0x1CE is
// one access to dword 0x1CC with bytes 2-3, while a word access to the odd port 0x1CF is
// split by the CPU into byte 3 of dword 0x1CC (low byte) and byte 0 of dword 0x1D0 (high
// byte). A data write is committed when its high byte arrives; byte 3 of 0x1CC means
// "data low byte" when written alone and "index high byte" when written with byte 2.
//
// Registers (index): 0 ID, 1 XRES, 2 YRES, 3 BPP, 4 ENABLE, 5 BANK, 6 VIRT_WIDTH,
// 7 VIRT_HEIGHT, 8 X_OFFSET, 9 Y_OFFSET, 10 VIDEO_MEMORY_64K (read only).
// Ours: 20h-24h picture position (BIOS Setup, for capture adapters that sample off-centre), one per group of video
// modes - 20h 720x400 text, 21h 400-line VGA graphics (8-dot), 22h 640x480 (VGA and ASVGA), 23h 800x600,
// 24h 1024x768: { V (signed: lines down), H (signed: pixels right) }. 0 = the standard position.
// 28h (read only): features of this hardware, for the VGA BIOS - bit 0 the bank window (H1), bit 1 the SVGA retrace
// in 3DAh (H2), bit 2 8-bit DAC read-back (H3), bit 3 the DirectDraw registers on the blitter's page (D3: one-write
// display start at E0FFF060h, scan line / vertical blank / flip pending status there); 0 on older bitstreams and in
// QEMU (unused indices read 0).
// ENABLE bits: 0 enabled, 1 GETCAPS (reads of XRES/YRES/BPP return the maxima),
//              5 8-bit DAC, 6 LFB enabled, 7 no-clear-memory.
// (H1, 5 Dec 2026) enabled without bit 6: the bank window - CPU accesses to A0000-AFFFF go to the framebuffer at
// BANK x 64 KB (mem_map.v) instead of the VGA. With bit 6 (our Windows driver, VBE modes set with the LFB bit) the
// window stays the VGA's: only the linear framebuffer at E0000000 reaches the frame.
// The scanout gets the mode and the byte offset of the first visible pixel.
// (D3, docs/DIRECTDRAW.md section 7) ds_we / ds_val: a one-write display start (byte offset, low 4 bits dropped) from
// the blitter's page; it replaces X_OFFSET / Y_OFFSET until one of them or ENABLE is written again.
module asvga #(
    parameter [15:0] VRAM_64K = 16'd32,         // reported video memory, in 64 KB units (2 MB)
    parameter [15:0] MAX_XRES = 16'd1024,
    parameter [15:0] MAX_YRES = 16'd768,
    parameter [15:0] MAX_BPP  = 16'd16
)(
    input               clk,
    input               rst_n,

    input       [15:0]  io_address,             // dword aligned
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    output reg  [31:0]  io_readdata,            // valid with the selected read (combinational)
    output              sel,                    // this access is ours

    output reg          enabled,
    output              dac8,                   // ENABLE bit 5: palette values are 8-bit
    output reg  [15:0]  xres,
    output reg  [15:0]  yres,
    output reg  [7:0]   bpp,
    output reg  [15:0]  virt_width,
    output reg  [23:0]  start_offset,           // bytes from the framebuffer base to pixel (0,0)
    output reg  [17:0]  stride,                 // bytes per framebuffer row
    output reg  [7:0]   offw_cnt,               // debug: ASVGA register writes (any index; wraps)
    output      [79:0]  pos,                    // picture positions 20h-24h: { 24h, ..., 20h } (quasi-static)
    output              win_en,                 // (H1) the bank window is on: enabled, LFB bit clear
    output      [7:0]   win_bank,               // (H1) BANK (64 KB units; the framebuffer window is 16 MB)
    input               ds_we,                  // (D3) one-write display start
    input       [23:0]  ds_val
);

wire at_1cc = io_address == 16'h01CC;
wire at_1d0 = io_address == 16'h01D0 && io_byteenable[0];
assign sel = (at_1cc && io_byteenable[3:2] != 2'b00) || at_1d0;

reg [15:0] index;
reg [7:0]  data_lo;                             // low byte of a split data write / read
reg [15:0] enable_reg, bank, virt_height, x_off, y_off;
reg        caps;
reg        ds_on;                               // (D3) the display start is ds_reg (else the VBE offsets)
reg [23:0] ds_reg;
reg [15:0] pos_r [0:4];
assign dac8 = enable_reg[5];
assign win_en = enabled && !enable_reg[6];
assign win_bank = bank[7:0];
assign pos  = { pos_r[4], pos_r[3], pos_r[2], pos_r[1], pos_r[0] };
wire       idx_pos = index >= 16'h20 && index <= 16'h24;

// ---------------------------------------------------------------- register read
reg [15:0] rd;
always @* begin
    case (index)
        16'd0:  rd = 16'hB0C5;
        16'd1:  rd = caps ? MAX_XRES : xres;
        16'd2:  rd = caps ? MAX_YRES : yres;
        16'd3:  rd = caps ? MAX_BPP  : { 8'd0, bpp };
        16'd4:  rd = enable_reg;
        16'd5:  rd = bank;
        16'd6:  rd = virt_width;
        16'd7:  rd = virt_height;
        16'd8:  rd = x_off;
        16'd9:  rd = y_off;
        16'd10: rd = VRAM_64K;
        16'h28: rd = 16'h000F;
        default: rd = idx_pos ? pos_r[index[2:0]] : 16'h0000;
    endcase
end

always @* begin
    io_readdata = 32'hFFFF_FFFF;
    if (at_1cc) begin
        if (io_byteenable[2]) io_readdata[23:16] = index[7:0];
        if (io_byteenable[3]) io_readdata[31:24] = io_byteenable[2] ? index[15:8] : rd[7:0];
    end else if (at_1d0) begin
        io_readdata[7:0] = rd[15:8];
    end
end

// ---------------------------------------------------------------- register write
task write_reg(input [15:0] v);
    case (index)
        16'd1: xres <= v;
        16'd2: yres <= v;
        16'd3: bpp  <= v[7:0];
        16'd4: begin
            enable_reg <= v;
            ds_on      <= 1'b0;
            caps       <= v[1];
            enabled    <= v[0];
            if (v[0] && virt_width < xres) virt_width <= xres;
            if (v[0] && virt_height < yres) virt_height <= yres;
        end
        16'd5: bank        <= v;
        16'd6: virt_width  <= v;
        16'd7: virt_height <= v;
        16'd8: begin x_off <= v; ds_on <= 1'b0; end
        16'd9: begin y_off <= v; ds_on <= 1'b0; end
        default: if (idx_pos) pos_r[index[2:0]] <= v;
    endcase
endtask

always @(posedge clk) begin
    if (!rst_n) begin
        index <= 16'd0; data_lo <= 8'd0;
        xres <= 16'd640; yres <= 16'd480; bpp <= 8'd16;
        enable_reg <= 16'd0; enabled <= 1'b0; caps <= 1'b0;
        bank <= 16'd0; virt_width <= 16'd640; virt_height <= 16'd480; x_off <= 16'd0; y_off <= 16'd0;
        offw_cnt <= 8'd0; ds_on <= 1'b0; ds_reg <= 24'd0;
        pos_r[0] <= 16'd0; pos_r[1] <= 16'd0; pos_r[2] <= 16'd0; pos_r[3] <= 16'd0; pos_r[4] <= 16'd0;
    end else if (io_write) begin
        if (at_1d0) offw_cnt <= offw_cnt + 8'd1;
        if (at_1cc && io_byteenable[3:2] == 2'b11)      index <= io_writedata[31:16];
        else if (at_1cc && io_byteenable[3:2] == 2'b01) index[7:0] <= io_writedata[23:16];
        else if (at_1cc && io_byteenable[3:2] == 2'b10) data_lo <= io_writedata[31:24];
        else if (at_1d0)                                write_reg({ io_writedata[7:0], data_lo });
    end
    if (rst_n && ds_we) begin ds_reg <= { ds_val[23:4], 4'd0 }; ds_on <= 1'b1; end
end

// ---------------------------------------------------------------- scanout parameters
// Registered: stride one clock behind the registers, start_offset two (it uses the registered stride and bytes per
// pixel; 85 MHz: bpp -> multiply -> multiply -> add was one clock). Both only change while the mode or the display
// start is being set; the scanout takes them at the frame start.
wire [4:0] bytes_pp = (bpp == 8'd8) ? 5'd1 : (bpp == 8'd15 || bpp == 8'd16) ? 5'd2 :
                      (bpp == 8'd24) ? 5'd3 : 5'd4;
reg [4:0]  bpp_q;
reg [20:0] stride_q;                            // full width (stride keeps 18 bits)
always @(posedge clk) begin
    bpp_q        <= bytes_pp;
    stride_q     <= virt_width * bytes_pp;
    stride       <= virt_width * bytes_pp;
    start_offset <= ds_on ? ds_reg : y_off * stride_q + x_off * bpp_q;
end

endmodule
