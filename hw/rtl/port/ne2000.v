// NE2000-compatible network card (DP8390 register set) for the Arty's MII Ethernet PHY
// (TI DP83848, 10/100). Our own implementation.
//
// I/O ports BASE..BASE+0x1F (0x300): 0x00-0x0F DP8390 registers (pages 0-2, CR.PS), 0x10
// remote-DMA data port (byte or word, DCR.WTS), 0x1F reset port. IRQ: |(ISR & IMR).
// NIC memory: 0x0000-0x001F station-address PROM (each byte doubled, "WW" NE2000
// signature at 14/15), 0x4000-0x7FFF 16 KB packet buffer (pages 0x40-0x7F).
//
// Transmit (CR.TXP): the frame at TPSR, TBCR bytes, padded to 60, CRC32 appended, goes
// out as MII nibbles with a preamble (tx_clk domain, through an async FIFO).
// Receive: MII nibbles -> bytes (rx_clk domain) -> async FIFO -> the receive engine:
// address filter (station address, broadcast with RCR.AB, multicast with RCR.AM, all with
// RCR.PRO), CRC check, frames under 64 bytes dropped; stored in the ring PSTART..PSTOP
// from CURR with the 4-byte header (status, next page, length incl. CRC); ring full ->
// ISR.OVW, frame dropped.
// Not implemented: loopback modes, tally counters (read 0), multicast hash filtering
// (RCR.AM accepts every multicast frame), 10 Mb/s-specific behaviour (the PHY's clocks
// adapt).
module ne2000 #(
    parameter [15:0] BASE = 16'h0300,
    parameter [47:0] MAC  = 48'h02_41_52_54_59_01
) (
    input               clk,
    input               rst_n,

    // I/O bus (pc_soc: dword-aligned address + byte enables, one-cycle strobes)
    input       [15:0]  io_address,
    input       [3:0]   io_byteenable,
    input               io_read,
    input               io_write,
    input       [31:0]  io_writedata,
    output              sel,
    output reg          io_readdatavalid,
    output reg  [31:0]  io_readdata,
    output              irq,

    // MII
    input               mii_tx_clk,
    output reg          mii_tx_en,
    output reg  [3:0]   mii_txd,
    input               mii_rx_clk,
    input               mii_rx_dv,
    input               mii_rx_er,
    input       [3:0]   mii_rxd
);

assign sel = io_address[15:5] == BASE[15:5];

// ---------------------------------------------------------------- registers
reg  [7:0]  cr;                                 // [1:0] STA/STP, [2] TXP, [5:3] RD, [7:6] PS
reg  [7:0]  pstart, pstop, bnry, tpsr, curr, isr, imr, rcr, tcr, dcr, tsr, rsr;
reg  [15:0] tbcr, rsar, rbcr;
reg  [47:0] par;
reg  [63:0] mar;
wire        stopped = cr[0];

assign irq = |(isr & imr & 8'h7F);

// ---------------------------------------------------------------- packet buffer (16 KB, 8192 x 16)
// port A: remote DMA (CPU) and the transmit engine; port B: the receive engine
(* ram_style = "block" *) reg [15:0] mem [0:8191];
reg  [12:0] a_addr;  reg [15:0] a_wdata; reg [1:0] a_we; reg [15:0] a_rdata;
reg  [12:0] b_addr;  reg [15:0] b_wdata; reg [1:0] b_we;
always @(posedge clk) begin
    if (a_we[0]) mem[a_addr][7:0]  <= a_wdata[7:0];
    if (a_we[1]) mem[a_addr][15:8] <= a_wdata[15:8];
    a_rdata <= mem[a_addr];
end
always @(posedge clk) begin
    if (b_we[0]) mem[b_addr][7:0]  <= b_wdata[7:0];
    if (b_we[1]) mem[b_addr][15:8] <= b_wdata[15:8];
end

function [7:0] prom(input [4:0] a);                 // byte address 0..31: each byte doubled
    reg [3:0] k;
    begin
        k = a[4:1];
        case (k)
            4'd0: prom = MAC[47:40]; 4'd1: prom = MAC[39:32]; 4'd2: prom = MAC[31:24];
            4'd3: prom = MAC[23:16]; 4'd4: prom = MAC[15:8];  4'd5: prom = MAC[7:0];
            4'd14, 4'd15: prom = 8'h57;
            default: prom = 8'h00;
        endcase
    end
endfunction
function in_ram(input [15:0] a); in_ram = a[15:14] == 2'b01; endfunction

// ---------------------------------------------------------------- CRC32 (Ethernet, reflected)
function [31:0] crc8(input [31:0] c, input [7:0] d);
    integer i;
    reg [31:0] x;
    begin
        x = c;
        for (i = 0; i < 8; i = i + 1)
            x = (x[0] ^ d[i]) ? ((x >> 1) ^ 32'hEDB88320) : (x >> 1);
        crc8 = x;
    end
endfunction

// ---------------------------------------------------------------- I/O access decode
wire [4:0]  off0 = { io_address[4:2], 2'b00 };
wire        acc_rd = io_read && sel;
wire        acc_wr = io_write && sel;
wire        data_port = io_address[4:2] == 3'd4;     // 0x10..0x13: lanes 0/1 are the data port
wire        reset_port = io_address[4:2] == 3'd7 && io_byteenable[3];   // 0x1F
wire        word_io = dcr[0] && io_byteenable[1:0] == 2'b11;
wire        dma_n2  = word_io;                       // bytes moved by this data-port access

// a register read (byte lane l -> register off0 + l)
function [7:0] reg_rd(input [3:0] r);
    begin
        case ({ cr[7:6], r })
            6'h00, 6'h10, 6'h20: reg_rd = cr;
            6'h01: reg_rd = 8'h00;                      // CLDA0
            6'h02: reg_rd = 8'h00;                      // CLDA1
            6'h03: reg_rd = bnry;
            6'h04: reg_rd = tsr;
            6'h05: reg_rd = 8'h00;                      // NCR
            6'h06: reg_rd = 8'h00;                      // FIFO
            6'h07: reg_rd = isr;
            6'h08: reg_rd = rsar[7:0];                  // CRDA0
            6'h09: reg_rd = rsar[15:8];                 // CRDA1
            6'h0A: reg_rd = 8'h50;                      // (8019-style ID, harmless)
            6'h0B: reg_rd = 8'h70;
            6'h0C: reg_rd = rsr;
            6'h0D, 6'h0E, 6'h0F: reg_rd = 8'h00;        // tally counters
            6'h11: reg_rd = par[47:40]; 6'h12: reg_rd = par[39:32]; 6'h13: reg_rd = par[31:24];
            6'h14: reg_rd = par[23:16]; 6'h15: reg_rd = par[15:8];  6'h16: reg_rd = par[7:0];
            6'h17: reg_rd = curr;
            6'h18: reg_rd = mar[7:0];   6'h19: reg_rd = mar[15:8];  6'h1A: reg_rd = mar[23:16];
            6'h1B: reg_rd = mar[31:24]; 6'h1C: reg_rd = mar[39:32]; 6'h1D: reg_rd = mar[47:40];
            6'h1E: reg_rd = mar[55:48]; 6'h1F: reg_rd = mar[63:56];
            6'h21: reg_rd = pstart; 6'h22: reg_rd = pstop;
            6'h24: reg_rd = tpsr;   6'h2C: reg_rd = rcr;   6'h2D: reg_rd = tcr;
            6'h2E: reg_rd = dcr;    6'h2F: reg_rd = imr;
            default: reg_rd = 8'h00;
        endcase
    end
endfunction

// ---------------------------------------------------------------- transmit / receive engines (state)
reg  [2:0]  rx_st;                              // 0 idle 1 data 2 header
reg  [7:0]  rx_page, rx_next, rx_status;
reg  [15:0] rx_wp;                              // write byte address
reg  [15:0] rx_len;
reg  [31:0] rx_crc;
reg  [47:0] rx_da;
reg         rx_acc_ok, rx_mcast, rx_drop;
reg  [1:0]  rx_hn;
reg         rx_done_ok, rx_done_ovw, rx_done_err;
reg         tx_busy;
reg  [15:0] tx_ptr, tx_cnt;                     // byte address in NIC memory, bytes left to read
reg  [10:0] tx_len;                             // bytes sent so far (for padding)
reg  [31:0] tx_crc;
reg  [2:0]  tx_ph;                              // 0 idle 1 data 2 pad 3 crc 4 done
reg  [1:0]  tx_ci;
reg         tx_rd_pend, tx_rd_pend2;            // port-A read in flight for TX (2 cycles: address, data)
reg         tx_hi;                              // which byte of a_rdata
wire        txf_full;
reg         txf_wr;
reg  [8:0]  txf_data;                           // [8] last byte

// remote DMA read pipeline: the CPU's read is answered one cycle later from a_rdata
reg         rd_pend, rd_pend2;                  // address set / data ready
reg  [3:0]  rd_lanes;
reg  [31:0] rd_regs;                            // register lanes read at the strobe
reg         rd_dma, rd_prom_v;
reg  [15:0] rd_prom;
reg         rd_odd;                             // byte read from the high half

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        cr <= 8'h21; isr <= 8'h80; imr <= 8'h00; dcr <= 8'h00; rcr <= 8'h00; tcr <= 8'h00;
        pstart <= 8'h46; pstop <= 8'h80; bnry <= 8'h46; curr <= 8'h47; tpsr <= 8'h40;
        tsr <= 8'h00; rsr <= 8'h00; tbcr <= 16'd0; rsar <= 16'd0; rbcr <= 16'd0;
        par <= MAC; mar <= 64'd0;
        io_readdatavalid <= 1'b0; rd_pend <= 1'b0; rd_pend2 <= 1'b0;
        tx_busy <= 1'b0; tx_ph <= 3'd0; tx_rd_pend <= 1'b0; tx_rd_pend2 <= 1'b0; txf_wr <= 1'b0;
        a_we <= 2'b00;
    end else begin
        io_readdatavalid <= 1'b0;
        a_we <= 2'b00;
        txf_wr <= 1'b0;

        // ---- answer a read two cycles after its strobe (port A: address, then data)
        rd_pend2 <= rd_pend;
        rd_pend  <= 1'b0;
        if (rd_pend2) begin
            io_readdatavalid <= 1'b1;
            io_readdata <= rd_regs;
            if (rd_dma) begin
                if (rd_prom_v)      io_readdata[15:0] <= rd_prom;
                else if (dcr[0] && rd_lanes[1:0] == 2'b11) io_readdata[15:0] <= a_rdata;
                else                io_readdata[7:0]  <= rd_odd ? a_rdata[15:8] : a_rdata[7:0];
            end
        end

        // ---- I/O strobes
        if (acc_rd) begin : rd_blk
            integer l;
            rd_pend <= 1'b1; rd_lanes <= io_byteenable; rd_dma <= 1'b0; rd_prom_v <= 1'b0;
            for (l = 0; l < 4; l = l + 1) rd_regs[l*8 +: 8] <= reg_rd(off0[3:0] + l[3:0]);
            if (data_port && io_byteenable[0]) begin
                rd_dma <= 1'b1;
                a_addr <= rsar[13:1]; rd_odd <= rsar[0];
                rd_prom_v <= !in_ram(rsar);
                rd_prom <= (rsar[15:5] == 11'd0) ? { prom(rsar[4:0] + 5'd1), prom(rsar[4:0]) } : 16'hFFFF;
                rsar <= rsar + (dma_n2 ? 16'd2 : 16'd1);
                if (rbcr <= (dma_n2 ? 16'd2 : 16'd1)) begin rbcr <= 16'd0; isr[6] <= 1'b1; end
                else rbcr <= rbcr - (dma_n2 ? 16'd2 : 16'd1);
            end
            if (reset_port) begin cr <= 8'h21; isr[7] <= 1'b1; tx_busy <= 1'b0; tx_ph <= 3'd0; end
        end

        if (acc_wr) begin : wr_blk
            integer l;
            reg [3:0] r;
            reg [7:0] d;
            for (l = 0; l < 4; l = l + 1) if (io_byteenable[l] && !(data_port && l < 2)) begin
                r = off0[3:0] + l[3:0];
                d = io_writedata[l*8 +: 8];
                if (off0 == 5'h1C) begin                    // 0x1C..0x1F: reset port
                    if (l == 3) begin cr <= 8'h21; isr[7] <= 1'b1; tx_busy <= 1'b0; tx_ph <= 3'd0; end
                end else if (off0[4] == 1'b0) begin
                    if (r == 4'h0) begin
                        cr <= { d[7:3], d[2] | cr[2], d[1:0] };
                        if (d[0]) begin isr[7] <= 1'b1; end            // STP
                        if (d[1]) isr[7] <= 1'b0;                      // STA
                        if (d[2] && !d[0] && !tx_busy) begin           // TXP
                            tx_busy <= 1'b1; tx_ph <= 3'd1; tx_ptr <= { tpsr, 8'h00 }; tx_cnt <= tbcr;
                            tx_len <= 11'd0; tx_crc <= 32'hFFFFFFFF; tx_hi <= 1'b0;
                        end
                        if (d[5:3] == 3'b100 || d[5]) ;                // abort / complete remote DMA
                    end else case (cr[7:6])
                    2'd0: case (r)
                        4'h1: pstart <= d;  4'h2: pstop <= d;  4'h3: bnry <= d;  4'h4: tpsr <= d;
                        4'h5: tbcr[7:0] <= d; 4'h6: tbcr[15:8] <= d;
                        4'h7: isr <= isr & ~d;                          // write 1 to clear
                        4'h8: rsar[7:0] <= d; 4'h9: rsar[15:8] <= d;
                        4'hA: rbcr[7:0] <= d; 4'hB: rbcr[15:8] <= d;
                        4'hC: rcr <= d; 4'hD: tcr <= d; 4'hE: dcr <= d; 4'hF: imr <= d;
                        default: ;
                    endcase
                    2'd1: case (r)
                        4'h1: par[47:40] <= d; 4'h2: par[39:32] <= d; 4'h3: par[31:24] <= d;
                        4'h4: par[23:16] <= d; 4'h5: par[15:8] <= d;  4'h6: par[7:0] <= d;
                        4'h7: curr <= d;
                        4'h8: mar[7:0] <= d;   4'h9: mar[15:8] <= d;  4'hA: mar[23:16] <= d;
                        4'hB: mar[31:24] <= d; 4'hC: mar[39:32] <= d; 4'hD: mar[47:40] <= d;
                        4'hE: mar[55:48] <= d; 4'hF: mar[63:56] <= d;
                        default: ;
                    endcase
                    default: ;
                    endcase
                end
            end
            // remote DMA write through the data port
            if (data_port && io_byteenable[0]) begin
                if (in_ram(rsar)) begin
                    a_addr <= rsar[13:1];
                    if (dma_n2) begin a_wdata <= io_writedata[15:0]; a_we <= 2'b11; end
                    else begin
                        a_wdata <= { io_writedata[7:0], io_writedata[7:0] };
                        a_we <= rsar[0] ? 2'b10 : 2'b01;
                    end
                end
                rsar <= rsar + (dma_n2 ? 16'd2 : 16'd1);
                if (rbcr <= (dma_n2 ? 16'd2 : 16'd1)) begin rbcr <= 16'd0; isr[6] <= 1'b1; end
                else rbcr <= rbcr - (dma_n2 ? 16'd2 : 16'd1);
            end
        end

        // ---- transmit engine. Port A: it sets the address only in a cycle without a CPU
        // strobe (both would set it); its data is taken two cycles later, unaffected by a
        // CPU access in between (the RAM samples the address one edge after it is set).
        tx_rd_pend2 <= tx_rd_pend;
        tx_rd_pend  <= 1'b0;
        if (tx_busy) begin
            case (tx_ph)
            3'd1: begin                                 // frame data from the buffer
                if (!tx_rd_pend && !tx_rd_pend2 && !txf_full && !txf_wr && !acc_rd && !acc_wr) begin
                    if (tx_cnt == 16'd0) tx_ph <= 3'd2;
                    else begin a_addr <= tx_ptr[13:1]; tx_rd_pend <= 1'b1; tx_hi <= tx_ptr[0]; end
                end
            end
            3'd2: begin                                 // pad to 60
                if (!txf_full && !txf_wr) begin
                    if (tx_len >= 11'd60) begin tx_ph <= 3'd3; tx_ci <= 2'd0; end
                    else begin
                        txf_wr <= 1'b1; txf_data <= 9'h000; tx_crc <= crc8(tx_crc, 8'h00);
                        tx_len <= tx_len + 11'd1;
                    end
                end
            end
            3'd3: begin                                 // CRC, least significant byte first
                if (!txf_full && !txf_wr) begin
                    txf_wr <= 1'b1;
                    txf_data <= { tx_ci == 2'd3, ~tx_crc[tx_ci*8 +: 8] };
                    tx_ci <= tx_ci + 2'd1;
                    if (tx_ci == 2'd3) tx_ph <= 3'd4;
                end
            end
            3'd4: begin                                 // done
                tx_busy <= 1'b0; tx_ph <= 3'd0;
                cr[2] <= 1'b0; tsr <= 8'h01; isr[1] <= 1'b1;
            end
            default: ;
            endcase
        end
        // a buffer byte read by the transmit engine arrives the cycle after its read
        if (tx_rd_pend2 && tx_ph == 3'd1) begin : txb
            reg [7:0] b;
            b = tx_hi ? a_rdata[15:8] : a_rdata[7:0];
            if (!in_ram(tx_ptr)) b = 8'hFF;
            txf_wr <= 1'b1; txf_data <= { 1'b0, b }; tx_crc <= crc8(tx_crc, b);
            tx_ptr <= tx_ptr + 16'd1; tx_cnt <= tx_cnt - 16'd1; tx_len <= tx_len + 11'd1;
        end

        // receive engine results
        if (rx_done_ok) begin curr <= rx_next; rsr <= rx_status; isr[0] <= 1'b1; end
        if (rx_done_ovw) isr[4] <= 1'b1;
        if (rx_done_err) begin rsr <= 8'h02; end    // CRC error: counted, nothing stored
    end
end

// ---------------------------------------------------------------- TX: async FIFO + MII side
wire        txf_empty;
wire [8:0]  txf_q;
wire        txf_rd;
reg  [2:0]  tx_rst_s;
always @(posedge mii_tx_clk or negedge rst_n) if (!rst_n) tx_rst_s <= 3'b111; else tx_rst_s <= { tx_rst_s[1:0], 1'b0 };
reg  [2:0]  sys_rst_s;
always @(posedge clk or negedge rst_n) if (!rst_n) sys_rst_s <= 3'b111; else sys_rst_s <= { sys_rst_s[1:0], 1'b0 };
wire [4:0]  txf_wcount;

async_fifo #(.WIDTH(9), .ABITS(4)) txf (
    .wr_clk(clk), .wr_rst(sys_rst_s[2]), .wr_en(txf_wr), .wr_data(txf_data), .full(txf_full), .wr_count(txf_wcount),
    .rd_clk(mii_tx_clk), .rd_rst(tx_rst_s[2]), .rd_en(txf_rd), .rd_data(txf_q), .empty(txf_empty)
);

// tx_clk side: wait for 8 bytes (or the last byte) queued, then preamble + bytes as nibbles
reg  [1:0]  mt_st;                              // 0 idle 1 preamble 2 data 3 gap
reg  [4:0]  mt_n;
reg         mt_hi;
reg  [3:0]  mt_ready;                           // bytes seen queued (sync of empty is enough)
reg  [3:0]  mt_wait;
assign txf_rd = mt_st == 2'd2 && mt_hi;         // pop as the high nibble goes out
always @(posedge mii_tx_clk or negedge rst_n) begin
    if (!rst_n) begin
        mt_st <= 2'd0; mii_tx_en <= 1'b0; mii_txd <= 4'h0; mt_n <= 5'd0; mt_hi <= 1'b0; mt_wait <= 4'd0;
    end else begin
        case (mt_st)
        2'd0: begin
            mii_tx_en <= 1'b0;
            // start after the queue has been non-empty for a while (the system side fills
            // it ~4x faster than the wire drains it)
            if (!txf_empty) begin
                if (mt_wait == 4'd15) begin mt_st <= 2'd1; mt_n <= 5'd0; mt_wait <= 4'd0; end
                else mt_wait <= mt_wait + 4'd1;
            end else mt_wait <= 4'd0;
        end
        2'd1: begin                                 // 15 x 5, then D (= 55 x7, D5)
            mii_tx_en <= 1'b1;
            mii_txd <= (mt_n == 5'd15) ? 4'hD : 4'h5;
            mt_n <= mt_n + 5'd1;
            if (mt_n == 5'd15) begin mt_st <= 2'd2; mt_hi <= 1'b0; end
        end
        2'd2: begin
            mii_tx_en <= 1'b1;
            if (!mt_hi) begin
                mii_txd <= txf_q[3:0]; mt_hi <= 1'b1;
            end else begin
                mii_txd <= txf_q[7:4]; mt_hi <= 1'b0;
                if (txf_q[8]) begin mt_st <= 2'd3; mt_n <= 5'd0; end
            end
        end
        2'd3: begin                                 // inter-frame gap: 24 nibble times
            mii_tx_en <= 1'b0;
            mt_n <= mt_n + 5'd1;
            if (mt_n == 5'd24) mt_st <= 2'd0;
        end
        endcase
    end
end

// ---------------------------------------------------------------- RX: MII side -> async FIFO
// entries: [9] end of frame, [8] error, [7:0] byte
reg  [2:0]  rx_rst_s;
always @(posedge mii_rx_clk or negedge rst_n) if (!rst_n) rx_rst_s <= 3'b111; else rx_rst_s <= { rx_rst_s[1:0], 1'b0 };
reg  [1:0]  mr_st;                              // 0 wait SFD 1 data
reg         mr_hi, mr_err, mr_dv_d;
reg  [3:0]  mr_lo, mr_prev;
reg         rxf_wr;
reg  [9:0]  rxf_data;
wire        rxf_full;
always @(posedge mii_rx_clk or negedge rst_n) begin
    if (!rst_n) begin
        mr_st <= 2'd0; mr_hi <= 1'b0; mr_err <= 1'b0; rxf_wr <= 1'b0; mr_dv_d <= 1'b0; mr_prev <= 4'h0;
    end else begin
        rxf_wr <= 1'b0;
        mr_dv_d <= mii_rx_dv;
        if (mii_rx_dv) begin
            if (mii_rx_er) mr_err <= 1'b1;
            case (mr_st)
            2'd0: begin                             // preamble 5 5 ... 5 D
                if (mii_rxd == 4'hD && mr_prev == 4'h5) begin mr_st <= 2'd1; mr_hi <= 1'b0; end
                mr_prev <= mii_rxd;
            end
            2'd1: begin
                if (!mr_hi) begin mr_lo <= mii_rxd; mr_hi <= 1'b1; end
                else begin
                    mr_hi <= 1'b0;
                    if (!rxf_full) begin rxf_wr <= 1'b1; rxf_data <= { 2'b00, mii_rxd, mr_lo }; end
                    else mr_err <= 1'b1;            // overrun
                end
            end
            default: ;
            endcase
        end else if (mr_dv_d) begin                 // end of frame
            if (mr_st == 2'd1) begin rxf_wr <= 1'b1; rxf_data <= { 1'b1, mr_err | mr_hi, 8'h00 }; end
            mr_st <= 2'd0; mr_err <= 1'b0; mr_prev <= 4'h0;
        end
    end
end

wire        rxf_empty;
wire [9:0]  rxf_q;
reg         rxf_rd;
async_fifo #(.WIDTH(10), .ABITS(5)) rxf (
    .wr_clk(mii_rx_clk), .wr_rst(rx_rst_s[2]), .wr_en(rxf_wr), .wr_data(rxf_data), .full(rxf_full), .wr_count(),
    .rd_clk(clk), .rd_rst(sys_rst_s[2]), .rd_en(rxf_rd), .rd_data(rxf_q), .empty(rxf_empty)
);

// ---------------------------------------------------------------- RX: receive engine (port B)

// accept: station address, broadcast (AB), multicast (AM), everything (PRO)
wire        da_bcast = rx_da == 48'hFFFFFFFFFFFF;
wire        da_mcast = rx_da[40];
wire        da_match = (rx_da == par) || (da_bcast && rcr[2]) || (da_mcast && !da_bcast && rcr[3]) || rcr[4];

// next page after p (ring PSTART..PSTOP)
function [7:0] pnext(input [7:0] p); pnext = (p + 8'd1 >= pstop) ? pstart : p + 8'd1; endfunction

always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        rx_st <= 3'd0; rxf_rd <= 1'b0; b_we <= 2'b00;
        rx_done_ok <= 1'b0; rx_done_ovw <= 1'b0; rx_done_err <= 1'b0;
    end else begin
        rxf_rd <= 1'b0; b_we <= 2'b00;
        rx_done_ok <= 1'b0; rx_done_ovw <= 1'b0; rx_done_err <= 1'b0;
        case (rx_st)
        3'd0: if (!rxf_empty && !rxf_rd) begin
            if (rxf_q[9]) rxf_rd <= 1'b1;               // stray end marker
            else begin
                rx_page <= curr; rx_wp <= { curr, 8'h04 }; rx_len <= 16'd0;
                rx_crc <= 32'hFFFFFFFF; rx_drop <= stopped || rcr[5];
                rx_st <= 3'd1;
            end
        end
        3'd1: if (!rxf_empty && !rxf_rd) begin
            rxf_rd <= 1'b1;
            if (rxf_q[9]) begin                         // end of frame
                if (rx_drop) rx_st <= 3'd0;
                else if (rxf_q[8] || rx_crc != 32'hDEBB20E3 || rx_len < 16'd64) begin
                    rx_done_err <= rxf_q[8] || rx_crc != 32'hDEBB20E3;
                    rx_st <= 3'd0;
                end else begin
                    rx_status <= { 2'b00, rx_mcast, 4'b0000, 1'b1 };    // PHY bit, PRX
                    // the next frame starts on the page after the last byte written
                    rx_next <= (rx_wp[7:0] == 8'h00) ? rx_wp[15:8] : pnext(rx_wp[15:8]);
                    rx_hn <= 2'd0; rx_st <= 3'd2;
                end
            end else begin
                rx_crc <= crc8(rx_crc, rxf_q[7:0]);
                rx_len <= rx_len + 16'd1;
                if (rx_len < 16'd6) rx_da <= { rx_da[39:0], rxf_q[7:0] };
                if (rx_len == 16'd6) begin              // destination complete: filter
                    rx_mcast <= da_mcast;
                    if (!da_match) rx_drop <= 1'b1;
                end
                if (!rx_drop) begin
                    b_addr <= rx_wp[13:1];
                    b_wdata <= { rxf_q[7:0], rxf_q[7:0] };
                    b_we <= rx_wp[0] ? 2'b10 : 2'b01;
                    // advance; wrap at PSTOP; full when the next page reaches BNRY
                    if (rx_wp[7:0] == 8'hFF) begin
                        rx_wp <= { pnext(rx_wp[15:8]), 8'h00 };
                        if (pnext(rx_wp[15:8]) == bnry) begin rx_drop <= 1'b1; rx_done_ovw <= 1'b1; end
                    end else rx_wp <= rx_wp + 16'd1;
                end
            end
        end
        3'd2: begin                                     // the 4-byte header at the frame's first page
            b_addr <= { rx_page[5:0], 7'd0 } + { 12'd0, rx_hn[0] };
            case (rx_hn)
                2'd0: begin b_wdata <= { rx_next, rx_status }; b_we <= 2'b11; end
                2'd1: begin b_wdata <= rx_len; b_we <= 2'b11; end          // length incl. CRC
                default: ;
            endcase
            rx_hn <= rx_hn + 2'd1;
            if (rx_hn == 2'd1) begin rx_done_ok <= 1'b1; rx_st <= 3'd0; end
        end
        default: rx_st <= 3'd0;
        endcase
    end
end


endmodule
