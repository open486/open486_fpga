// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// USB host line layer (one port): bytes in and out of the wire.
// Written from the USB 2.0 specification, chapter 7.1 (signalling): NRZI, bit stuffing, SYNC, EOP, reset.
//
// Low speed (FS = 0): 1.5 Mbit/s with clk at 12 MHz, CPB = 8 clocks per bit; J = (D+ 0, D- 1), K = (1, 0).
// FS = 1 swaps J / K for a later full-speed variant (spec usbhost_spec.md, step S6); CPB is then 4 at 48 MHz.
//
// Transmit: tx_go starts a packet: SYNC, then bytes from tx_data (taken with a tx_take pulse at each byte start;
// tx_end = no more bytes; with tx_crc, the CRC16 of the bytes after the PID follows), bit stuffing after six 1s (also after the last bit), EOP: two bits SE0 and one bit J,
// then the outputs float again. eop_go sends only an EOP (the low-speed keep-alive). reset_drv drives SE0 while
// it is 1 (bus reset). The lines are driven only while sending.
// Receive (while not sending): a K after idle starts a packet. The bit cell restarts at every J / K change and
// the bit is sampled in its middle, so the device's clock may differ (+-1.5 % at low speed): stuffing brings a
// change at least every seven bits. NRZI decoded, stuff bits removed (a seventh 1 = error), SYNC (zeros, then a
// 1) skipped; each byte gives rx_byte with rx_data, the end gives rx_eop with rx_err = a stuff error, a SYNC
// error or a bit count that is not a whole number of bytes; rx_crc_ok = the CRC16 residual of the bits after the
// PID is right (a data packet's own CRC included).
// CRC16 (x^16 + x^15 + x^2 + 1, preset 1s, sent inverted, LSB first) is computed bit-serially here, in one
// register for both directions (never at the same time).
module usbh_line #(
    parameter FS  = 0,
    parameter CPB = 8
)(
    input               clk,
    input               rst,
    input               dp_i, dm_i,
    output reg          dp_o, dm_o,
    output reg          oe,

    input               tx_go,
    input       [7:0]   tx_data,
    input               tx_end,
    input               tx_crc,         // append CRC16 over the bytes after the first (PID)
    output reg          tx_take,
    output              tx_busy,
    input               eop_go,
    input               reset_drv,

    output reg          rx_active,
    output reg          rx_byte,
    output reg  [7:0]   rx_data,
    output reg          rx_eop,
    output reg          rx_err,
    output              rx_crc_ok,      // at rx_eop: CRC16 over the bytes after the PID (with its CRC) checks

    output      [1:0]   line            // synchronised { D+, D- }
);

localparam DW = $clog2(CPB);
localparam [0:0] FSB = FS;

// ---------------------------------------------------------------- line in
reg [1:0] dp_s, dm_s;
always @(posedge clk) begin dp_s <= { dp_s[0], dp_i }; dm_s <= { dm_s[0], dm_i }; end
wire dp = dp_s[1], dm = dm_s[1];
assign line = { dp, dm };
wire se0 = !dp && !dm;
wire kst = FS ? (!dp && dm) : (dp && !dm);     // the line shows K
wire jst = FS ? (dp && !dm) : (!dp && dm);     // J

// ---------------------------------------------------------------- transmit
localparam T_IDLE = 2'd0, T_BITS = 2'd1, T_SE0 = 2'd2, T_J = 2'd3;
reg [1:0]    ts;
reg [DW-1:0] tdiv;
reg [7:0]    tsh;
reg [2:0]    tbit;
reg [2:0]    tones;
reg          thave;             // tsh holds bits still to send
reg          tk;                // the level being driven: 1 = K
reg          teop;              // SE0 bits sent
reg [2:0]    tph;               // byte being sent: 0 SYNC, 1 PID, 2 data, 3 CRC low, 4 CRC high
reg          tcrc_en;
reg [15:0]   crc;               // CRC16, transmit or receive
// (the CRC register is updated in its own block below, from both sides)
assign tx_busy = ts != T_IDLE;
wire tstep = tdiv == CPB - 1;

// ---------------------------------------------------------------- receive state (used by the CRC below)
localparam R_IDLE = 2'd0, R_SYNC = 2'd1, R_DATA = 2'd2, R_WAITJ = 2'd3;
reg [1:0]    rs;
reg [DW-1:0] rdiv;
reg          rk_prev;           // the level at the last sample (1 = K)
reg          rk_last;           // the level one clock ago, for change detection
reg [2:0]    rones;
reg [2:0]    rbit;
reg [2:0]    rzeros;
reg          rbad;
reg          rdat;              // past the PID: bits go into the CRC
assign rx_crc_ok = crc == 16'hB001;
wire         rchg  = (kst || jst) && (kst != rk_last);
wire         rsamp = rdiv == CPB / 2 - 1;

// ---------------------------------------------------------------- CRC16 (one register, both directions)
wire c_init = (!rst && !reset_drv && ts == T_IDLE && tx_go) || (!rst && !oe && rs == R_IDLE && kst);
wire c_tx   = !rst && !reset_drv && ts == T_BITS && tstep && tones != 3'd6 && thave && tph == 3'd2;
wire c_rx   = !rst && !oe && rs == R_DATA && rsamp && !se0 && !(rbad && jst) && rones != 3'd6 && rdat;
wire c_bit  = c_tx ? tsh[0] : (kst == rk_prev);
wire [15:0] crc_n = (c_tx || c_rx) ? { 1'b0, crc[15:1] } ^ ((crc[0] ^ c_bit) ? 16'hA001 : 16'h0000) : crc;

always @(posedge clk) begin
    tx_take <= 1'b0;
    if (rst) begin
        ts <= T_IDLE; oe <= 1'b0; dp_o <= 1'b0; dm_o <= 1'b0; tdiv <= 0;
    end else if (reset_drv) begin
        ts <= T_IDLE; oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;
    end else begin
        tdiv <= (ts == T_IDLE || tstep) ? {DW{1'b0}} : tdiv + 1'b1;
        case (ts)
        T_IDLE: begin
            oe <= 1'b0;
            if (tx_go) begin
                // SYNC is 80h (LSB first: seven 0s, a 1); its first bit (0) is a change from J to K: driven now
                ts <= T_BITS; tsh <= 8'h40; tbit <= 3'd1; tones <= 3'd0; thave <= 1'b1;
                tph <= 3'd0; tcrc_en <= tx_crc;
                tk <= 1'b1; oe <= 1'b1; { dp_o, dm_o } <= FSB ? 2'b01 : 2'b10;
            end else if (eop_go) begin
                ts <= T_SE0; teop <= 1'b0; oe <= 1'b1; dp_o <= 1'b0; dm_o <= 1'b0;
            end
        end
        T_BITS: if (tstep) begin
            if (tones == 3'd6) begin                    // stuff bit: a change, no data
                tk <= ~tk; { dp_o, dm_o } <= (~tk ^ FSB) ? 2'b10 : 2'b01; tones <= 3'd0;
            end else if (thave) begin
                if (!tsh[0]) begin tk <= ~tk; { dp_o, dm_o } <= (~tk ^ FSB) ? 2'b10 : 2'b01; tones <= 3'd0; end
                else tones <= tones + 3'd1;
                tsh  <= { 1'b0, tsh[7:1] };
                tbit <= tbit + 3'd1;
                if (tbit == 3'd7) begin
                    if (tph <= 3'd2 && !tx_end)  begin tsh <= tx_data; tx_take <= 1'b1; tph <= tph == 3'd0 ? 3'd1 : 3'd2; end
                    else if (tph <= 3'd2 && tcrc_en) begin tsh <= ~crc_n[7:0];  tph <= 3'd3; end   // (with this bit)
                    else if (tph == 3'd3)        begin tsh <= ~crc[15:8]; tph <= 3'd4; end
                    else thave <= 1'b0;
                end
            end else begin                              // all bits (and a last stuff bit) out: EOP
                ts <= T_SE0; teop <= 1'b0; dp_o <= 1'b0; dm_o <= 1'b0;
            end
        end
        T_SE0: if (tstep) begin
            teop <= 1'b1;
            if (teop) begin ts <= T_J; { dp_o, dm_o } <= FSB ? 2'b10 : 2'b01; end
        end
        T_J: if (tstep) begin ts <= T_IDLE; oe <= 1'b0; end
        endcase
    end
end

// ---------------------------------------------------------------- receive
always @(posedge clk) begin
    rx_byte <= 1'b0; rx_eop <= 1'b0;
    if (kst || jst) rk_last <= kst;
    if (rst || oe) begin
        rs <= R_IDLE; rx_active <= 1'b0; rk_last <= 1'b0;
    end else begin
        rdiv <= (rchg || rdiv == CPB - 1) ? {DW{1'b0}} : rdiv + 1'b1;
        case (rs)
        R_IDLE: if (kst) begin
            rs <= R_SYNC; rx_active <= 1'b1;
            rk_prev <= 1'b0; rones <= 3'd0; rzeros <= 3'd0; rbad <= 1'b0; rx_err <= 1'b0; rdat <= 1'b0;
        end
        R_SYNC, R_DATA: if (rsamp) begin
            if (se0) begin
                rs <= R_WAITJ;
                rx_eop <= 1'b1;
                rx_err <= rbad || rs == R_SYNC || rbit != 3'd0;
            end else if (rbad && jst) begin             // after an error, idle J: give up on this packet
                rs <= R_IDLE; rx_active <= 1'b0; rx_eop <= 1'b1; rx_err <= 1'b1;
            end else begin
                rk_prev <= kst;
                if (rones == 3'd6) begin                // a stuff bit: must be a change
                    rones <= 3'd0;
                    if (kst == rk_prev) rbad <= 1'b1;
                end else if (kst != rk_prev) begin      // a 0
                    rones <= 3'd0;
                    if (rs == R_SYNC) rzeros <= (rzeros == 3'd7) ? rzeros : rzeros + 3'd1;
                    else begin rx_data <= { 1'b0, rx_data[7:1] }; rbit <= rbit + 3'd1; if (rbit == 3'd7) begin rx_byte <= 1'b1; rdat <= 1'b1; end end
                end else begin                          // a 1
                    rones <= rones + 3'd1;
                    if (rs == R_SYNC) begin
                        rs <= R_DATA; rbit <= 3'd0;
                        if (rzeros < 3'd3) rbad <= 1'b1;
                    end else begin rx_data <= { 1'b1, rx_data[7:1] }; rbit <= rbit + 3'd1; if (rbit == 3'd7) begin rx_byte <= 1'b1; rdat <= 1'b1; end end
                end
            end
        end
        R_WAITJ: if (jst) begin rs <= R_IDLE; rx_active <= 1'b0; end
        endcase
    end
end

always @(posedge clk) crc <= c_init ? 16'hFFFF : crc_n;

endmodule
