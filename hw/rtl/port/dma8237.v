// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// The PC's ISA DMA: two 8237s and the page registers.
//   00h-0Fh  slave: channels 0-3, 8-bit (channel 1: the Sound Blaster; 2: the floppy controller, fdc.v)
//   C0h-DFh  master: channels 4-7, 16-bit, at even ports (4: the cascade; 5: the Sound Blaster 16's high DMA)
//   80h-8Fh  page registers (87h 83h 81h 82h for channels 0-3, 8Fh 8Bh 89h 8Ah for 4-7; all 16 read back what was
//            written - 80h is also the BIOS POST code port)
// Per controller: address / count (base and current, through the byte flip-flop), mode, single / all mask, request,
// command (bit 2: disable), status { requests, terminal counts (cleared by reading) }, master clear, clear flip-flop,
// clear masks. The registers are LUT RAM; one engine serves all channels, one transfer per request: slave channels
// first (they cascade through channel 4), lowest channel first. 8-bit: byte at { page, address }; 16-bit: word at
// { page[7:1], address, 0 } (count in words). Read (memory -> device), write (device -> memory; a channel with no
// device writes FFh), verify; increment / decrement, auto-initialize; at terminal count the channel masks itself
// unless it auto-initializes. Memory-to-memory and the cascade / block modes' bus-holding are not modelled.
// Register reads: rd is the first cycle of a read; rdata is valid from the next cycle on.
module dma8237 (
    input               clk,
    input               rst_n,
    input       [4:0]   a,                      // port low bits: slave 0-F, master (C0h + ...) 0-1F, page 0-F
    input               s_sel,                  // 00h-0Fh
    input               m_sel,                  // C0h-DFh
    input               p_sel,                  // 80h-8Fh
    input               wr,
    input               rd,
    input       [7:0]   wdata,
    output reg  [7:0]   rdata,

    // memory: 8-bit and 16-bit masters (24-bit ISA addresses; avm_dma_arb)
    output reg  [31:0]  b_address,
    output reg          b_read,
    output reg          b_write,
    output reg  [7:0]   b_writedata,
    input               b_waitrequest,
    input               b_readdatavalid,
    input       [7:0]   b_readdata,
    output reg  [31:0]  w_address,
    output reg          w_read,
    output reg          w_write,
    output reg  [15:0]  w_writedata,
    input               w_waitrequest,
    input               w_readdatavalid,
    input       [15:0]  w_readdata,

    // devices: channel 1 (8-bit) and channel 5 (16-bit)
    input               dreq1,
    output reg          dack1,                  // one cycle: dack_data8 valid / dev_data8 taken
    output reg  [7:0]   dack_data8,
    input       [7:0]   dev_data8,
    input               dreq5,
    output reg          dack5,
    input               dreq2,                  // channel 2 (8-bit; its data on dack_data8 too)
    output reg          dack2,
    output reg          dtc2,                   // with dack2: the last byte
    input       [7:0]   dev_data2,
    output reg  [15:0]  dack_data16,
    input       [15:0]  dev_data16
);

// ---------------------------------------------------------------- registers
// cur / base: index { controller, channel, 0 address / 1 count }
reg  [15:0] cur  [0:15];
reg  [15:0] base [0:15];
reg  [7:0]  page [0:15];
reg  [1:0]  ff;                                 // byte flip-flops (per controller)
reg  [3:0]  mask [0:1];
reg  [3:0]  tc   [0:1];
reg  [3:0]  sreq [0:1];
reg  [1:0]  dis;
reg  [5:0]  mode [0:7];                         // { mode[7:6], decrement, auto-init, type[1:0] } (8237 bits 7:2)

// the CPU's port: controller, register (slave numbering)
wire        c_ctl = m_sel;
wire [3:0]  c_reg = m_sel ? a[4:1] : a[3:0];
wire        c_on  = (s_sel || (m_sel && !a[0]));                        // (master: odd ports unused)
wire        c_rw  = c_on && c_reg < 4'd8;                               // address / count of a channel
wire [3:0]  c_idx = { c_ctl, c_reg[2:1], c_reg[0] };
wire        c_ff  = ff[c_ctl];
wire [15:0] c_cur = cur[c_idx];
wire [15:0] c_base = base[c_idx];
wire [3:0]  c_bit = 4'd1 << wdata[1:0];
wire [3:0]  hw_req [0:1];
assign hw_req[0] = { 1'b0, dreq2, dreq1, 1'b0 };
assign hw_req[1] = { 2'b00, dreq5, 1'b0 };

// ---------------------------------------------------------------- engine
localparam E_IDLE = 3'd0, E_LA = 3'd1, E_LC = 3'd2, E_MEM = 3'd3, E_DATA = 3'd4, E_WA = 3'd5, E_WC = 3'd6;
reg  [2:0]  es;
reg         e_ctl;
reg  [1:0]  e_ch;
reg  [15:0] e_addr, e_cnt;
reg  [7:0]  e_page;
wire [3:0]  e_idx_a = { e_ctl, e_ch, 1'b0 };
wire [3:0]  e_idx_c = { e_ctl, e_ch, 1'b1 };
wire [5:0]  e_mode  = mode[{ e_ctl, e_ch }];
wire        e_tc    = e_cnt == 16'd0;
wire        e_busy  = b_read || b_write || w_read || w_write;
wire        e_wait  = e_ctl ? w_waitrequest : b_waitrequest;
// requests: slave first, the lowest channel first; master channel 4 is the cascade
wire [3:0]  s_act = (hw_req[0] | sreq[0]) & ~mask[0] & { 4{!dis[0]} };
wire [3:0]  m_act = (hw_req[1] | sreq[1]) & ~mask[1] & { 4{!dis[1]} } & 4'b1110;
wire        any   = s_act != 4'd0 || m_act != 4'd0;
wire        pick_ctl = s_act == 4'd0;
wire [3:0]  pick_v   = pick_ctl ? m_act : s_act;
wire [1:0]  pick_ch  = pick_v[0] ? 2'd0 : pick_v[1] ? 2'd1 : pick_v[2] ? 2'd2 : 2'd3;
// the channel's page register
function [3:0] pg(input c, input [1:0] ch);
    case ({ c, ch })
    3'd0: pg = 4'h7; 3'd1: pg = 4'h3; 3'd2: pg = 4'h1; 3'd3: pg = 4'h2;
    3'd4: pg = 4'hF; 3'd5: pg = 4'hB; 3'd6: pg = 4'h9; default: pg = 4'hA;
    endcase
endfunction

// ---------------------------------------------------------------- RAM writes: the CPU first, else the engine
wire        c_wr   = wr && c_rw;
wire        e_wr   = (es == E_WA || es == E_WC) && !c_wr;
wire [15:0] e_wa_v = (e_tc && e_mode[2]) ? base[e_idx_a] : e_mode[3] ? e_addr - 16'd1 : e_addr + 16'd1;
wire [15:0] e_wc_v = (e_tc && e_mode[2]) ? base[e_idx_c] : e_cnt - 16'd1;
always @(posedge clk) begin
    if (c_wr) begin
        cur[c_idx]  <= c_ff ? { wdata, c_cur[7:0] }  : { c_cur[15:8], wdata };
        base[c_idx] <= c_ff ? { wdata, c_base[7:0] } : { c_base[15:8], wdata };
    end else if (e_wr) cur[es == E_WA ? e_idx_a : e_idx_c] <= (es == E_WA) ? e_wa_v : e_wc_v;
    if (wr && p_sel) page[a[3:0]] <= wdata;
end

integer k;
always @(posedge clk) begin
    if (!rst_n) begin
        ff <= 2'b00; dis <= 2'b00; rdata <= 8'hFF;
        for (k = 0; k < 2; k = k + 1) begin mask[k] <= 4'hF; tc[k] <= 4'h0; sreq[k] <= 4'h0; end
        for (k = 0; k < 8; k = k + 1) mode[k] <= 6'd0;
        es <= E_IDLE; e_ctl <= 1'b0; e_ch <= 2'd0;
        b_read <= 1'b0; b_write <= 1'b0; w_read <= 1'b0; w_write <= 1'b0; dack1 <= 1'b0; dack5 <= 1'b0;
        dack2 <= 1'b0; dtc2 <= 1'b0;
    end else begin
        dack1 <= 1'b0; dack5 <= 1'b0; dack2 <= 1'b0; dtc2 <= e_tc;

        // ---- register reads
        if (rd) begin
            if (p_sel) rdata <= page[a[3:0]];
            else if (c_rw) rdata <= c_ff ? c_cur[15:8] : c_cur[7:0];
            else if (c_on && c_reg == 4'd8) begin
                rdata <= { hw_req[c_ctl] | sreq[c_ctl], tc[c_ctl] }; tc[c_ctl] <= 4'h0;
            end else if (c_on && c_reg == 4'hF) rdata <= { 4'hF, mask[c_ctl] };
            else rdata <= c_on ? 8'h00 : 8'hFF;
        end
        if ((rd || wr) && c_rw) ff[c_ctl] <= !c_ff;

        // ---- register writes
        if (wr && c_on) case (c_reg)
            4'h8: dis[c_ctl] <= wdata[2];
            4'h9: sreq[c_ctl] <= wdata[2] ? (sreq[c_ctl] | c_bit) : (sreq[c_ctl] & ~c_bit);
            4'hA: mask[c_ctl] <= wdata[2] ? (mask[c_ctl] | c_bit) : (mask[c_ctl] & ~c_bit);
            4'hB: mode[{ c_ctl, wdata[1:0] }] <= wdata[7:2];
            4'hC: ff[c_ctl] <= 1'b0;
            4'hD: begin ff[c_ctl] <= 1'b0; mask[c_ctl] <= 4'hF; tc[c_ctl] <= 4'h0; sreq[c_ctl] <= 4'h0; dis[c_ctl] <= 1'b0; end
            4'hE: mask[c_ctl] <= 4'h0;
            4'hF: mask[c_ctl] <= wdata[3:0];
            default: ;
        endcase

        // ---- the engine (a CPU write to the channel registers holds it a clock)
        case (es)
        E_IDLE: if (any && !dack1 && !dack5 && !dack2) begin
            e_ctl <= pick_ctl; e_ch <= pick_ch; es <= E_LA;
        end
        E_LA: begin e_addr <= cur[e_idx_a]; e_page <= page[pg(e_ctl, e_ch)]; es <= E_LC; end
        E_LC: begin
            e_cnt <= cur[e_idx_c];
            // memory: read for type 10, write for 01; verify (00 / 11) moves nothing
            if (!e_ctl) begin
                b_address <= { 8'd0, e_page, e_addr };
                b_read <= e_mode[1:0] == 2'b10;
                b_write <= e_mode[1:0] == 2'b01; b_writedata <= (e_ch == 2'd1) ? dev_data8 : (e_ch == 2'd2) ? dev_data2 : 8'hFF;
            end else begin
                w_address <= { 8'd0, e_page[7:1], e_addr, 1'b0 };
                w_read <= e_mode[1:0] == 2'b10;
                w_write <= e_mode[1:0] == 2'b01; w_writedata <= (e_ch == 2'd1) ? dev_data16 : 16'hFFFF;
            end
            es <= E_MEM;
        end
        E_MEM: if (!e_busy || !e_wait) begin                                                   // verify, or the command taken
            b_read <= 1'b0; b_write <= 1'b0; w_read <= 1'b0; w_write <= 1'b0;
            if (b_read || w_read) es <= E_DATA;
            else begin                                                                          // write / verify: done
                if (e_ch == 2'd1) begin dack1 <= !e_ctl; dack5 <= e_ctl; end
                if (e_ch == 2'd2) dack2 <= !e_ctl;
                es <= E_WA;
            end
        end
        E_DATA: if (e_ctl ? w_readdatavalid : b_readdatavalid) begin
            dack_data8 <= b_readdata; dack_data16 <= w_readdata;
            if (e_ch == 2'd1) begin dack1 <= !e_ctl; dack5 <= e_ctl; end
            if (e_ch == 2'd2) dack2 <= !e_ctl;
            es <= E_WA;
        end
        E_WA: if (!c_wr) es <= E_WC;
        default: if (!c_wr) begin                                                               // E_WC
            if (e_tc) begin
                tc[e_ctl] <= tc[e_ctl] | (4'd1 << e_ch);
                if (!e_mode[2]) mask[e_ctl] <= mask[e_ctl] | (4'd1 << e_ch);
            end
            sreq[e_ctl] <= sreq[e_ctl] & ~(4'd1 << e_ch);                                     // a software request: one transfer
            es <= E_IDLE;
        end
        endcase
        if (wr && c_on && c_reg == 4'hD && c_ctl == e_ctl && es != E_IDLE && es != E_DATA && es != E_MEM) es <= E_IDLE;
    end
end

endmodule
