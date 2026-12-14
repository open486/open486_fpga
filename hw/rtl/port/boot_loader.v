// Boot loader: copies the ROM image into main memory, then reports done.
//
// Stands in for the original Nios II firmware's "load the BIOS" step. The SoC holds the
// CPU in reset until `done`. The image is two parts back to back: words [0, SPLIT) go
// to DEST (the 64 KB system BIOS at 0xF0000), words [SPLIT, ROM_WORDS) to DEST2 (the
// 32 KB VGA BIOS at 0xC0000). Its source is either
//   FLASH = 0: a block RAM initialised from ROM_INIT ($readmemh, one 32-bit word per
//              line), or
//   FLASH = 1: the SPI configuration flash, from byte FLASH_ADDR (READ command 0x03,
//              3-byte address, mode 0, SCK = clk / (2 * SPI_DIV)). The clock simply
//              pauses while each 16-byte line is written. Bytes are little-endian
//              (byte 0 of the image is the low byte of word 0, as in ROM_INIT).
//
// Avalon-MM master: 4-dword write bursts.
module boot_loader #(
    parameter FLASH      = 0,
    parameter ROM_INIT   = "",
    parameter ROM_WORDS  = 24576,               // 96 KB
    parameter SPLIT      = 16384,
    parameter DEST       = 32'h000F_0000,
    parameter DEST2      = 32'h000C_0000,
    parameter [23:0] FLASH_ADDR = 24'hC0_0000,  // 12 MB: above any bitstream in the 16 MB flash
    parameter SPI_DIV    = 2                    // half period in clk cycles (50 MHz / 4 = 12.5 MHz)
)(
    input               clk,
    input               rst_n,

    output reg  [31:0]  address,
    output      [3:0]   byteenable,
    output              write,
    output      [31:0]  writedata,
    output      [2:0]   burstcount,
    input               waitrequest,

    // SPI flash (FLASH = 1); idle (cs_n high) once done
    output reg          spi_cs_n,
    output reg          spi_sck,
    output reg          spi_mosi,
    input               spi_miso,

    output reg          done
);

localparam AW = $clog2(ROM_WORDS);

assign byteenable = 4'hF;
assign burstcount = 3'd4;

reg [127:0] line;
reg [1:0]   beat;
reg [AW-1:0] line_base;                         // dword index of this line
wire [31:0] line_dest = (line_base < SPLIT) ? DEST  + { line_base, 2'b00 }
                                            : DEST2 + { line_base - SPLIT, 2'b00 };
assign writedata = line[beat*32 +: 32];

generate if (!FLASH) begin : g_bram
// ================================================================ block RAM source
reg [31:0] rom [0:ROM_WORDS-1];
initial if (ROM_INIT != "") $readmemh(ROM_INIT, rom);

reg [AW-1:0] raddr;
reg [31:0]   rom_q;
always @(posedge clk) rom_q <= rom[raddr];

localparam L_FETCH = 2'd0, L_WRITE = 2'd1, L_DONE = 2'd2;
reg [1:0] state;
reg [2:0] phase;                                // fetch: 0..4 (data lags the address by one)
assign write = (state == L_WRITE);

always @(posedge clk) begin
    spi_cs_n <= 1'b1; spi_sck <= 1'b0; spi_mosi <= 1'b0;
    if (!rst_n) begin
        state     <= L_FETCH;
        phase     <= 3'd0;
        beat      <= 2'd0;
        raddr     <= {AW{1'b0}};
        line_base <= {AW{1'b0}};
        address   <= DEST;
        done      <= 1'b0;
    end else case (state)
        L_FETCH: begin
            phase <= phase + 3'd1;
            if (phase < 3'd3) raddr <= raddr + 1'b1;
            if (phase != 3'd0) line[(phase - 3'd1)*32 +: 32] <= rom_q;
            if (phase == 3'd4) begin
                phase   <= 3'd0;
                beat    <= 2'd0;
                address <= line_dest;
                state   <= L_WRITE;
            end
        end
        L_WRITE: if (!waitrequest) begin
            beat <= beat + 2'd1;
            if (beat == 2'd3) begin
                if (line_base == ROM_WORDS - 4) begin
                    state <= L_DONE;
                end else begin
                    line_base <= line_base + 3'd4;
                    raddr     <= line_base + 3'd4;
                    state     <= L_FETCH;
                end
            end
        end
        L_DONE: done <= 1'b1;
        default: state <= L_DONE;
    endcase
end

end else begin : g_flash
// ================================================================ SPI flash source
// S_WAKE: 16 clocks with cs_n high (the STARTUPE2 clock path ignores the first few
// edges after configuration). S_CMD: 32 bits out (0x03 + address). S_DATA: bytes in,
// one line at a time. Each bit: SCK low for SPI_DIV clocks (MOSI changes), high for
// SPI_DIV clocks; MISO is sampled on the last clock of the high half.
localparam S_WAKE = 3'd0, S_CMD = 3'd1, S_DATA = 3'd2, S_WRITE = 3'd3, S_DONE = 3'd4;
reg [2:0]  state;
reg [7:0]  div;
reg        half;                                // 0: SCK low half, 1: high half
reg [5:0]  bitn;                                // bits left in the command / wake clocks
reg [31:0] cmd;
reg [6:0]  dbit;                                // bit within the line (0..127)
reg [7:0]  shift;
wire       tick = (div == SPI_DIV - 1);
assign write = (state == S_WRITE);

always @(posedge clk) begin
    if (!rst_n) begin
        state     <= S_WAKE;
        div       <= 8'd0;
        half      <= 1'b0;
        bitn      <= 6'd16;
        cmd       <= { 8'h03, FLASH_ADDR };
        dbit      <= 7'd0;
        beat      <= 2'd0;
        line_base <= {AW{1'b0}};
        address   <= DEST;
        done      <= 1'b0;
        spi_cs_n  <= 1'b1;
        spi_sck   <= 1'b0;
        spi_mosi  <= 1'b0;
    end else case (state)
        S_WAKE, S_CMD, S_DATA: begin
            div <= tick ? 8'd0 : div + 8'd1;
            if (tick) begin
                half    <= !half;
                spi_sck <= !half;
                if (half) begin                 // falling edge now: the bit is done
                                                // (MISO is sampled here, at the end of the high half)
                    case (state)
                        S_WAKE: begin
                            bitn <= bitn - 6'd1;
                            if (bitn == 6'd1) begin
                                state    <= S_CMD;
                                bitn     <= 6'd32;
                                spi_cs_n <= 1'b0;
                                spi_mosi <= cmd[31];
                                cmd      <= { cmd[30:0], 1'b0 };
                            end
                        end
                        S_CMD: begin
                            bitn <= bitn - 6'd1;
                            if (bitn == 6'd1) state <= S_DATA;
                            else begin
                                spi_mosi <= cmd[31];
                                cmd      <= { cmd[30:0], 1'b0 };
                            end
                        end
                        default: begin           // S_DATA: sample MISO, the bit completes
                            shift <= { shift[6:0], spi_miso };
                            dbit  <= dbit + 7'd1;
                            if (dbit[2:0] == 3'd7)
                                line[dbit[6:3]*8 +: 8] <= { shift[6:0], spi_miso };
                            if (dbit == 7'd127) begin
                                beat    <= 2'd0;
                                address <= line_dest;
                                state   <= S_WRITE;
                            end
                        end
                    endcase
                end
            end
        end
        S_WRITE: if (!waitrequest) begin
            beat <= beat + 2'd1;
            if (beat == 2'd3) begin
                if (line_base == ROM_WORDS - 4) begin
                    state    <= S_DONE;
                    spi_cs_n <= 1'b1;
                end else begin
                    line_base <= line_base + 3'd4;
                    state     <= S_DATA;
                end
            end
        end
        default: begin
            spi_cs_n <= 1'b1;
            spi_sck  <= 1'b0;
            done     <= 1'b1;
        end
    endcase
end

end endgenerate

endmodule
