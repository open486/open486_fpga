// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// I2S transmitter for a slave DAC (Digilent Pmod I2S2: CS4344, "I2S" format, up to 24 bits). docs/AUDIO.md.
//
// Two clocks: clk (the system clock, any frequency) carries the mixer's output pcm_l / pcm_r, a staircase in
// real time; mclk (fixed, MCLK_FS x Fs) runs the serial side. MCLK itself leaves the chip through the caller's
// clock-forwarding ODDR; this module makes LRCK, SCLK (64 x Fs = mclk / (MCLK_FS / 64)) and SDIN.
//
// Crossing: a toggle request / acknowledge. mclk side: when the synchronized ack equals req, copy hold into x and
// flip req. clk side: when the synchronized req differs from ack, hold <= pcm and ack <= req. hold changes only
// while the mclk side is not copying, and is stable for >= 2 mclk edges before it copies (both sides recover from
// any state: no reset needed). x is refreshed every few mclk cycles.
//
// Each channel's word is the mean of the 64 x values taken once per SCLK bit over the frame before it (a box
// filter over one frame against the aliasing of the DSP / FM sample rates against Fs), as 16 + 6 fraction bits,
// sent as the top BITS bits of a 24-bit word (BITS = 24: all 22 bits + 2 zeros).
//
// Frame: 64 SCLK, LRCK low = left. LRCK changes with SCLK falling; the MSB comes one SCLK later (the I2S delay
// bit), BITS bits MSB first, then zeros to the end of the 32-bit slot. Outputs are registers on mclk.
module i2s_tx #(
    parameter MCLK_FS = 256,                    // MCLK / LRCK: a multiple of 128 (256, 384, 512)
    parameter BITS    = 24                      // data bits per word: 16..24
) (
    input                   clk,
    input      signed [15:0] pcm_l,             // clk domain
    input      signed [15:0] pcm_r,
    input                   mclk,
    output reg              lrck = 1'b0,        // mclk domain
    output reg              sclk = 1'b0,
    output reg              sdin = 1'b0
);

localparam DIV = MCLK_FS / 64;                  // mclk cycles per SCLK bit (even)

// ---------------------------------------------------------------- clk side
(* ASYNC_REG = "TRUE" *) reg [1:0] req_s = 2'b00;
reg                ack = 1'b0;
reg signed [15:0]  hold_l = 16'sd0, hold_r = 16'sd0;
always @(posedge clk) begin
    req_s <= { req_s[0], req };
    if (req_s[1] != ack) begin
        hold_l <= pcm_l; hold_r <= pcm_r;
        ack <= req_s[1];
    end
end

// ---------------------------------------------------------------- mclk side
(* ASYNC_REG = "TRUE" *) reg [1:0] ack_s = 2'b00;
reg                req = 1'b0;
reg signed [15:0]  x_l = 16'sd0, x_r = 16'sd0;
always @(posedge mclk) begin
    ack_s <= { ack_s[0], ack };
    if (ack_s[1] == req) begin
        x_l <= hold_l; x_r <= hold_r;
        req <= ~req;
    end
end

reg  [7:0]          ph = 8'd0;                  // mclk cycle within the bit, 0..DIV-1
reg  [5:0]          bn = 6'd0;                  // bit within the frame, 0..63 (32..63 = right)
reg  signed [21:0]  acc_l = 22'sd0, acc_r = 22'sd0;
reg  [BITS-1:0]     sh = {BITS{1'b0}};
wire                bit_start = ph == 8'd0;
wire signed [21:0]  xl22 = { { 6{x_l[15]} }, x_l };
wire signed [21:0]  xr22 = { { 6{x_r[15]} }, x_r };
wire [23:0]         word_l = { acc_l, 2'b00 };  // the frame's mean, 16.6 bits, as 24 bits
wire [23:0]         word_r = { acc_r, 2'b00 };
always @(posedge mclk) begin
    ph <= (ph == DIV - 1) ? 8'd0 : ph + 8'd1;
    if (ph == DIV / 2) sclk <= 1'b1;            // SCLK rises mid-bit: the DAC samples there
    if (bit_start) begin
        bn   <= bn + 6'd1;
        sclk <= 1'b0;
        lrck <= bn[5];
        if (bn[4:0] == 5'd0) begin
            // a channel's slot starts: its delay bit now, its last frame's mean from the next bit on
            sdin <= 1'b0;
            sh   <= bn[5] ? word_r[23 -: BITS] : word_l[23 -: BITS];
        end else begin
            sdin <= sh[BITS-1];
            sh   <= { sh[BITS-2:0], 1'b0 };     // (zeros after the word)
        end
        // the box filter: one x per bit, a window per channel ending where its slot starts
        acc_l <= ((bn == 6'd0)  ? 22'sd0 : acc_l) + xl22;
        acc_r <= ((bn == 6'd32) ? 22'sd0 : acc_r) + xr22;
    end
end

endmodule
