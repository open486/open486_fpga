// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Settings flash: lets the BIOS keep its settings in the SPI configuration flash (docs/SYS_BIOS.md
// "Settings flash"). Software never supplies an opcode or an upper address bit - this is what keeps the
// bitstream (at 0) and the BIOS (at C00000h) out of its reach:
//   - the only opcodes this module can send are the constants below: READ 03, WREN 06, PP 02, SE D8, RDSR 05,
//     CLSR 30, WRDI 04. No register write (WRR 01), bulk erase, quad or other command exists here.
//   - READ, PP and SE are sent with the address { F9h or FDh, 0h, 12 address bits }: the top eleven bits, bit 17-12
//     are wired. PP wraps inside its 256 / 512 byte page in the flash itself; SE erases the block that holds the
//     address: 64 KB, or 256 KB on the S25FL128S's uniform-256-KB type (F80000h-FBFFFFh / FC0000h-FFFFFFh). So
//     nothing below F80000h can change, whichever type is fitted; the two blocks are separate sectors on both, and
//     neither is in the 4 KB parameter area (first or last 128 KB) of the 64 KB type.
//   - PP and SE need the four-word key first, and lock again when they start; LOCK (the BIOS sends it before it
//     boots the OS) closes everything until the next reset.
// One word port at BASE (lanes 2-3 of its dword; other access sizes are ignored):
//   write  { Ah, command, data }: 1 KEY (56 4E A9 B1 in a row; any other locks), 2 address bits 7-0, 3 { block = bit
//          4, address bits 11-8 }, 4 open a read, 5 open a program, 6 erase the block, 7 transfer one byte (program:
//          data; read: the next byte), 8 close (a program starts), 9 lock until reset, B one byte of the disc
//          record's slot (shifted in: the slot, the block, the sequence number's high byte, its low byte), C arm it
//   read   { 5h, unlocked, error, transfer open, busy, last byte read }
// Opening a read also needs the key. Never waits: software polls busy. After PP / SE the status register is polled
// here (busy meanwhile); a failure (P_ERR / E_ERR, where the S25FL-S stays "busy") is cleared with CLSR + WRDI and
// shows as the error bit until the next program / erase.
// After a reset (POLL = 1) the flash may still be erasing (reset pressed while saving): idle_ok stays 0 - the boot
// loader waits - until it answers "not busy". A status of FFh (no flash) counts as idle.
// The CD-ROM disc record (docs/SYS_BIOS.md "Settings flash"): the disc menu (cd_menu.v) can change the disc at any
// time, long after LOCK, so the BIOS arms this module before it locks: the next free 16-byte slot (block and slot,
// below 254) and the next sequence number. After LOCK, each request (hw_req: the disc's flags, its name's CRC-16 and its
// size) is written there as a type 3 record ('V' 'S' 3 flags seq name-CRC size 01 00 CRC, byte 12 = 1: written by the
// menu), with its CRC-16 (CCITT, FFFFh, of bytes 0-13), and the slot and the sequence number move on. Nothing is
// erased and nothing outside the slots from the armed one to 253 of that block's first 4 KB is written; a full block
// takes no more (the BIOS's next save moves to the other block). The data is not read back: a record cut short fails
// its CRC and the one before it counts.
module flash_nv #(
    parameter POLL = 1
)(
    input               clk,
    input               rst_n,

    input       [15:0]  io_address,             // dword-aligned
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    output reg  [15:0]  rdata,                  // lanes 2-3, the cycle after the read; else FFFFh

    output reg          idle_ok,                // the flash is not busy (since the reset): the boot loader may read
    input               enable,                 // the boot loader is done (until then commands are ignored)
    input               hw_req,                 // the disc menu's record (a pulse)
    input               hw_fd,                  // (FLOPPY) ... the floppy drive's: type 4 instead of 3
    input       [7:0]   hw_flags,
    input       [15:0]  hw_ncrc,
    input       [31:0]  hw_size,
    output reg          spi_cs_n,
    output reg          spi_sck,
    output              spi_mosi,
    input               spi_miso
);
localparam [15:0] BASE = 16'h888C;

// ---------------------------------------------------------------- the port
reg        we;
reg [3:0]  cmd;
reg [7:0]  d;
wire       here = io_address == BASE && io_byteenable == 4'b1100;
reg        unlocked, dead, err, is_rd, is_er, busy;
reg [1:0]  key_n;
wire       open;
reg [7:0]  sh;
always @(posedge clk) begin
    we  <= rst_n && enable && io_write && here && io_writedata[31:28] == 4'hA;
    cmd <= io_writedata[27:24];
    d   <= io_writedata[23:16];
    if (!(io_read && here)) rdata <= 16'hFFFF;
    else rdata <= { 4'h5, unlocked, err, open, busy, sh };
end
wire [7:0] key = key_n[1] ? (key_n[0] ? 8'hB1 : 8'hA9) : (key_n[0] ? 8'h4E : 8'h56);

// ---------------------------------------------------------------- the sequencer
// Every state but IDLE and STREAM shifts one byte, with cs_n high in the gaps (tCS, and the first clocks after
// configuration that the STARTUPE2 clock path drops). A bit is four clocks: SCK low, low, high, high; MISO is
// sampled at the end of the high half, as in boot_loader.v (12.5 MHz).
localparam [3:0] IDLE = 4'd0, WAKE = 4'd1, GAPS = 4'd2, RDSR = 4'd3, STAT = 4'd4, GAPC = 4'd5, CLSR = 4'd6,
                 GAPD = 4'd7, WRDI = 4'd8, WREN = 4'd9, GAPW = 4'd10, OPC = 4'd11, AD2 = 4'd12, AD1 = 4'd13,
                 AD0 = 4'd14, STREAM = 4'd15;
reg [3:0]  st;
reg        run;                                 // a byte is being shifted
reg [4:0]  cnt;
reg        blk;
reg [11:0] adr;
reg        stat_in;                             // the status byte is complete in sh
// the disc record (hardware writes)
reg [31:0] h_cfg;
reg        h_armed, h_blk, h_pend;
reg [7:0]  h_slot;
reg [15:0] h_seq;
`ifdef FLOPPY
reg        h_fd, w_fd;                          // type 4: the floppy image (docs/FLOPPY.md)
`else
wire       w_fd = 1'b0;
`endif
reg [7:0]  h_fl, w_fl;                          // the request / the record being written
reg [15:0] h_nc, w_nc, h_crc;
reg [31:0] h_sz, w_sz;
reg [2:0]  h_st, h_bit;
reg [4:0]  h_i;
localparam [2:0] H_IDLE = 3'd0, H_CRC = 3'd1, H_OPEN = 3'd2, H_BYTES = 3'd3, H_DONE = 3'd4;
function [7:0] rec_byte(input [3:0] i);
    case (i)
    4'd0: rec_byte = 8'h56;         4'd1: rec_byte = 8'h53;          4'd2: rec_byte = w_fd ? 8'h04 : 8'h03;      4'd3: rec_byte = w_fl;
    4'd4: rec_byte = h_seq[7:0];    4'd5: rec_byte = h_seq[15:8];    4'd6: rec_byte = w_nc[7:0];  4'd7: rec_byte = w_nc[15:8];
    4'd8: rec_byte = w_sz[7:0];     4'd9: rec_byte = w_sz[15:8];     4'd10: rec_byte = w_sz[23:16]; 4'd11: rec_byte = w_sz[31:24];
    4'd12: rec_byte = 8'h01;        4'd13: rec_byte = 8'h00;         4'd14: rec_byte = h_crc[7:0]; default: rec_byte = h_crc[15:8];
    endcase
endfunction
wire [7:0] h_byte = rec_byte(h_i[3:0]);
assign open     = st == STREAM;
assign spi_mosi = sh[7];
wire       gap  = st == WAKE || st == GAPS || st == GAPC || st == GAPD || st == GAPW;
wire       last = run && cnt == 5'd31;

always @(posedge clk) begin
    if (!rst_n) begin
        st <= POLL ? WAKE : IDLE; run <= 1'b0; cnt <= 5'd0;
        spi_cs_n <= 1'b1; spi_sck <= 1'b0; sh <= 8'h00;
        idle_ok <= POLL ? 1'b0 : 1'b1; busy <= POLL ? 1'b1 : 1'b0; stat_in <= 1'b0;
        unlocked <= 1'b0; dead <= 1'b0; key_n <= 2'd0; err <= 1'b0; is_rd <= 1'b0; is_er <= 1'b0;
        blk <= 1'b0; adr <= 12'd0;
        h_armed <= 1'b0; h_pend <= 1'b0; h_st <= H_IDLE;
    end else begin
        // ---- the disc record: a request (once armed), its CRC, the program (only after LOCK: no BIOS transfer then)
        if (hw_req && h_armed) begin h_pend <= 1'b1; h_fl <= hw_flags; h_nc <= hw_ncrc; h_sz <= hw_size; end
`ifdef FLOPPY
        if (hw_req && h_armed) h_fd <= hw_fd;
        if (h_st == H_IDLE && h_pend && dead && st == IDLE && h_slot < 8'd254) w_fd <= h_fd;
`endif
        case (h_st)
        H_IDLE: if (h_pend && dead && st == IDLE && h_slot < 8'd254) begin
            h_pend <= hw_req; w_fl <= h_fl; w_nc <= h_nc; w_sz <= h_sz;
            h_st <= H_CRC; h_crc <= 16'hFFFF; h_i <= 5'd0; h_bit <= 3'd0;
        end
        H_CRC: begin
            h_crc <= { h_crc[14:0], 1'b0 } ^ ((h_crc[15] ^ h_byte[3'd7 - h_bit]) ? 16'h1021 : 16'h0000);
            h_bit <= h_bit + 3'd1;
            if (h_bit == 3'd7) begin h_i <= h_i + 5'd1; if (h_i == 5'd13) h_st <= H_OPEN; end
        end
        H_OPEN: begin
            blk <= h_blk; adr <= { h_slot[7:0], 4'h0 }; is_rd <= 1'b0; is_er <= 1'b0; busy <= 1'b1; err <= 1'b0;
            st <= WREN; h_i <= 5'd0; h_st <= H_BYTES;
        end
        H_DONE: if (st == IDLE) begin h_slot <= h_slot + 8'd1; h_seq <= h_seq + 16'd1; h_st <= H_IDLE; end
        default: ;
        endcase
        // ---- commands
        if (we && !dead) begin
            if (cmd == 4'd1) begin
                key_n    <= (d == key) ? key_n + 2'd1 : 2'd0;
                unlocked <= d == key && key_n == 2'd3;
            end else key_n <= 2'd0;
            if (cmd == 4'd2) adr[7:0] <= d;
            if (cmd == 4'd3) { blk, adr[11:8] } <= d[4:0];
            if (cmd == 4'd9) begin dead <= 1'b1; unlocked <= 1'b0; end
            if (cmd == 4'hB) h_cfg <= { h_cfg[23:0], d };
            if (cmd == 4'hC) begin h_armed <= 1'b1; h_slot <= h_cfg[31:24]; h_blk <= h_cfg[16]; h_seq <= h_cfg[15:0]; end
            if (st == IDLE && unlocked && (cmd == 4'd4 || cmd == 4'd5 || cmd == 4'd6)) begin
                is_rd <= cmd == 4'd4; is_er <= cmd == 4'd6; busy <= 1'b1;
                st    <= cmd == 4'd4 ? OPC : WREN;
                if (cmd != 4'd4) begin unlocked <= 1'b0; err <= 1'b0; end
            end
        end
        // ---- the byte shifter
        if (run) begin
            cnt <= cnt + 5'd1;
            if (cnt[1:0] == 2'd1) spi_sck <= 1'b1;
            if (cnt[1:0] == 2'd3) begin
                spi_sck <= 1'b0;
                sh <= { sh[6:0], spi_miso };
            end
            if (last) begin
                run <= 1'b0;
                case (st)
                WAKE: st <= GAPS;
                GAPS: st <= RDSR;
                RDSR: st <= STAT;
                STAT: ;                         // decided below, when the whole byte is in sh
                GAPC: st <= CLSR;
                CLSR: st <= GAPD;
                GAPD: st <= WRDI;
                WRDI: st <= GAPS;
                WREN: st <= GAPW;
                GAPW: st <= OPC;
                OPC:  st <= AD2;
                AD2:  st <= AD1;
                AD1:  st <= AD0;
                AD0:  if (is_er) st <= GAPS; else begin st <= STREAM; busy <= 1'b0; end
                STREAM: busy <= 1'b0;
                default: st <= IDLE;
                endcase
                stat_in <= st == STAT;
            end
        end else if (st == STAT && stat_in) begin
            stat_in <= 1'b0;
            if (!sh[0] || sh == 8'hFF) begin st <= IDLE; busy <= 1'b0; idle_ok <= 1'b1; end
            else if (sh[5] || sh[6])   begin st <= GAPC; err <= 1'b1; end
            else                       st <= GAPS;
        end else if (st == IDLE) begin
            spi_cs_n <= 1'b1;
        end else if (st == STREAM) begin
            if (h_st == H_BYTES) begin
                if (h_i == 5'd16) begin spi_cs_n <= 1'b1; st <= GAPS; busy <= 1'b1; h_st <= H_DONE; end
                else begin run <= 1'b1; busy <= 1'b1; sh <= h_byte; h_i <= h_i + 5'd1; end
            end else if (we && !dead && cmd == 4'd7) begin
                run <= 1'b1; busy <= 1'b1; sh <= d;
            end else if (we && !dead && cmd == 4'd8) begin
                spi_cs_n <= 1'b1;
                st <= is_rd ? IDLE : GAPS; busy <= !is_rd;
            end
        end else begin
            run <= 1'b1;
            spi_cs_n <= gap;
            case (st)
            RDSR: sh <= 8'h05;
            CLSR: sh <= 8'h30;
            WRDI: sh <= 8'h04;
            WREN: sh <= 8'h06;
            OPC:  sh <= is_rd ? 8'h03 : is_er ? 8'hD8 : 8'h02;
            AD2:  sh <= { 5'b11111, blk, 2'b01 };
            AD1:  sh <= { 4'b0000, adr[11:8] };
            AD0:  sh <= is_er ? 8'h00 : adr[7:0];
            default: sh <= 8'h00;
            endcase
        end
    end
end

endmodule
