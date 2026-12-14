// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// USB host transactions (one port), on usbh_line. Written from the USB 2.0 specification, chapter 8 (packets,
// CRCs, transactions, handshakes).
//
// go starts one transaction (kind SETUP / IN / OUT, address, endpoint):
//   SETUP / OUT: token, then DATA0 / DATA1 (tog; SETUP is always DATA0) with olen bytes (obyte at oidx), then the
//                device's handshake: res ACK / NAK / STALL.
//   IN:          token, then the device's DATA0 / DATA1 (res DATA: rbuf / rlen / rtog, answered with ACK) or its
//                NAK / STALL.
//   No answer within TOUT bit times: res TOUT. A received packet with a PID that is not expected, a bad CRC16,
//   a stuff / SYNC / bit-count error, more than 8 data bytes, or a PID that does not fit: res ERR (not ACKed).
// done pulses with res; the caller retries. A DATA packet is ACKed even if its toggle is not the one the caller
// expects (rtog tells: a repeat after a lost ACK) - the caller drops it.
// CRC16 is done in usbh_line (tx_crc appends it, rx_crc_ok checks it); the token's CRC5 is made here.
module usbh_xact #(
    parameter CPB  = 8,
    parameter TOUT = 24                         // bit times from the end of our packet to the device's SYNC
)(
    input               clk,
    input               rst,

    input               go,
    input       [1:0]   kind,                   // 0 SETUP, 1 IN, 2 OUT
    input       [6:0]   addr,
    input       [3:0]   endp,
    input               tog,                    // OUT: DATA1
    input       [3:0]   olen,                   // OUT / SETUP data bytes (0-8)
    output      [2:0]   oidx,
    input       [7:0]   obyte,
    output reg          done,
    output reg  [2:0]   res,
    output reg  [63:0]  rbuf,                   // IN data: byte i in [8i+7:8i]
    output reg  [3:0]   rlen,
    output reg          rtog,
    output              busy,

    output reg          tx_go,
    output      [7:0]   tx_data,
    output              tx_end,
    output              tx_crc,
    input               tx_take,
    input               tx_busy,
    input               rx_active,
    input               rx_byte,
    input       [7:0]   rx_data,
    input               rx_eop,
    input               rx_err,
    input               rx_crc_ok
);

localparam K_SETUP = 2'd0, K_IN = 2'd1, K_OUT = 2'd2;
localparam RES_ACK = 3'd0, RES_NAK = 3'd1, RES_STALL = 3'd2, RES_DATA = 3'd3, RES_TOUT = 3'd4, RES_ERR = 3'd5;
localparam [7:0] P_OUT = 8'hE1, P_IN = 8'h69, P_SETUP = 8'h2D, P_DATA0 = 8'hC3, P_DATA1 = 8'h4B,
                 P_ACK = 8'hD2, P_NAK = 8'h5A, P_STALL = 8'h1E;

// ---------------------------------------------------------------- CRCs
// CRC5 of a token's 11 bits (address, then endpoint, LSB first): x^5 + x^2 + 1, preset 1s, sent inverted, its
// highest bit first - so the byte holds it bit-reversed.
function [4:0] crc5(input [10:0] d);
    integer i; reg [4:0] c; reg fb;
    begin
        c = 5'h1F;
        for (i = 0; i < 11; i = i + 1) begin fb = d[i] ^ c[4]; c = { c[3:0], 1'b0 } ^ (fb ? 5'h05 : 5'h00); end
        crc5 = { ~c[0], ~c[1], ~c[2], ~c[3], ~c[4] };
    end
endfunction

// ---------------------------------------------------------------- state
localparam X_IDLE = 3'd0, X_TOK = 3'd1, X_GAP = 3'd2, X_DATA = 3'd3, X_WAIT = 3'd4, X_RX = 3'd5, X_ACK = 3'd6, X_PRE = 3'd7;
reg [2:0]  xs;
reg [1:0]  k;
reg [6:0]  a;
reg [3:0]  e;
reg        t;
reg [3:0]  n;                   // OUT bytes
reg [1:0]  pk;                  // packet being sent: 0 token, 1 data, 2 ACK
reg [3:0]  tidx;                // its next byte
reg [7:0]  tmr;
reg        sent;                // the packet's tx_go has been given (tx_busy follows a clock later)
reg [7:0]  pid;
reg [3:0]  rcnt;                // bytes after the PID
reg        rbig;
assign busy = xs != X_IDLE;
assign oidx = tidx[2:0] - 3'd1;

wire [10:0] tokd = { e, a };
wire [4:0]  c5   = crc5(tokd);
wire [7:0]  tpid = k == K_SETUP ? P_SETUP : k == K_IN ? P_IN : P_OUT;
assign tx_data = pk == 2'd2 ? P_ACK :
                 pk == 2'd0 ? (tidx == 4'd0 ? tpid : tidx == 4'd1 ? { e[0], a } : { c5, e[3:1] }) :
                 tidx == 4'd0 ? (t ? P_DATA1 : P_DATA0) : obyte;
assign tx_end  = pk == 2'd2 ? tidx >= 4'd1 : pk == 2'd0 ? tidx >= 4'd3 : tidx >= n + 4'd1;
assign tx_crc  = pk == 2'd1;

localparam integer GAP_CLK  = 2 * CPB;      // idle bus (J) after the last packet's EOP before we send
// idle: clocks since the bus was last busy (either direction), saturating at GAP_CLK
reg [7:0] idle;
always @(posedge clk)
    if (rst || tx_busy || rx_active) idle <= 8'd0;
    else if (idle != GAP_CLK) idle <= idle + 8'd1;
localparam integer TOUT_CLK = TOUT * CPB;

always @(posedge clk) begin
    done <= 1'b0; tx_go <= 1'b0;
    if (rst) begin
        xs <= X_IDLE;
    end else begin
        if (tx_take) tidx <= tidx + 4'd1;
        case (xs)
        X_IDLE: if (go) begin
            k <= kind; a <= addr; e <= endp; t <= kind == K_SETUP ? 1'b0 : tog; n <= kind == K_IN ? 4'd0 : olen;
            pk <= 2'd0; tidx <= 4'd0; sent <= 1'b0; xs <= X_PRE;
        end
        X_PRE: if (idle == GAP_CLK) begin tx_go <= 1'b1; xs <= X_TOK; end
        X_TOK, X_DATA, X_ACK: begin
            sent <= 1'b1;
            if (sent && !tx_busy) begin
                tmr <= 8'd0;
                if (xs == X_ACK) begin xs <= X_IDLE; done <= 1'b1; res <= RES_DATA; end
                else if (xs == X_TOK && k != K_IN) xs <= X_GAP;
                else xs <= X_WAIT;
            end
        end
        X_GAP: begin                            // inter-packet gap, then our data packet or ACK
            if (idle == GAP_CLK) begin
                tidx <= 4'd0; tx_go <= 1'b1; sent <= 1'b0;
                if (pk == 2'd2) xs <= X_ACK;
                else begin pk <= 2'd1; xs <= X_DATA; end
            end
        end
        X_WAIT: begin                           // the device's packet must start within TOUT bit times
            tmr <= tmr + 8'd1;
            if (rx_active) begin xs <= X_RX; rcnt <= 4'd0; rbig <= 1'b0; pid <= 8'h00; end
            else if (tmr == TOUT_CLK) begin xs <= X_IDLE; done <= 1'b1; res <= RES_TOUT; end
        end
        X_RX: begin
            if (rx_byte) begin
                if (pid == 8'h00) pid <= rx_data;
                else begin
                    if (!rcnt[3]) rbuf[8 * rcnt[2:0] +: 8] <= rx_data;
                    if (rcnt == 4'd10) rbig <= 1'b1; else rcnt <= rcnt + 4'd1;
                end
            end
            if (rx_eop) begin
                tmr <= 8'd0;
                if (rx_err || rbig) begin   // (a bad PID check nibble is never one of the PIDs below: ERR there)
                    xs <= X_IDLE; done <= 1'b1; res <= RES_ERR;
                end else if (k == K_IN && (pid == P_DATA0 || pid == P_DATA1)) begin
                    if (rcnt < 4'd2 || !rx_crc_ok) begin xs <= X_IDLE; done <= 1'b1; res <= RES_ERR; end
                    else begin rlen <= rcnt - 4'd2; rtog <= pid == P_DATA1; xs <= X_GAP; pk <= 2'd2; end
                end else if (rcnt != 4'd0) begin
                    xs <= X_IDLE; done <= 1'b1; res <= RES_ERR;
                end else begin
                    xs <= X_IDLE; done <= 1'b1;
                    res <= pid == P_NAK ? RES_NAK : pid == P_STALL ? RES_STALL :
                           (pid == P_ACK && k != K_IN) ? RES_ACK : RES_ERR;
                end
            end
        end
        endcase
    end
end

endmodule
