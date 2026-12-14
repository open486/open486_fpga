// Copyright 2026 Vayner Systems - Apache License 2.0 (see LICENSE / NOTICE)
//
// Virtual PS/2 device (keyboard or mouse) on a byte link to the keyboard controller (kbc8042.v).
//
// Answers the host commands a BIOS / OS sends (reset, identify, enable / disable reporting, LEDs, typematic, scan
// set, mouse resolution / sample rate / status, resend, echo), so the PC sees a real keyboard or mouse. Scan codes
// (keyboard, set 2) or movement packets (mouse) come in on in_valid/in_data one byte at a time (usb_keyboard /
// usb_mouse) and wait in a 16-byte FIFO with the replies; the controller takes them (d_pop) at its own pace.
module ps2_device #(
    parameter MOUSE = 0
)(
    input               clk,
    input               rst_n,

    input               h_valid,                // a byte from the host (controller)
    input       [7:0]   h_data,
    output              d_valid,                // the next byte for the host
    output      [7:0]   d_data,
    input               d_pop,

    input               in_valid,               // a byte to send to the host
    input       [7:0]   in_data,
    output              in_ready,

    output reg          enabled,                // host has enabled reporting (F4), for the translator
    output reg  [2:0]   leds,                   // keyboard: LEDs from command ED {caps, num, scroll}
    output              flushed                 // queue was cleared (mouse: any host byte), restart a packet
);

// ---------------------------------------------------------------- output FIFO
reg [7:0] fifo [0:15];
reg [3:0] f_wr, f_rd;
reg [4:0] f_cnt;
wire      f_empty = (f_cnt == 5'd0);
wire [7:0] f_head = fifo[f_rd];

reg       resp_push;                            // responder pushes have priority
reg [7:0] resp_byte;
wire      f_pop = d_pop && !f_empty;
reg       f_clear;
assign    flushed = f_clear;

assign in_ready = (f_cnt < 5'd12) && !resp_push;
wire   in_push  = in_valid && in_ready && enabled;  // drop host-bound data while disabled

always @(posedge clk) begin
    if (!rst_n || f_clear) begin
        f_wr <= 4'd0; f_rd <= 4'd0; f_cnt <= 5'd0;
    end else begin
        if (resp_push)    begin fifo[f_wr] <= resp_byte; f_wr <= f_wr + 4'd1; end
        else if (in_push) begin fifo[f_wr] <= in_data;   f_wr <= f_wr + 4'd1; end
        if (f_pop) f_rd <= f_rd + 4'd1;
        f_cnt <= f_cnt + ((resp_push || in_push) ? 5'd1 : 5'd0) - (f_pop ? 5'd1 : 5'd0);
    end
end

assign d_valid = !f_empty;
assign d_data  = f_head;

// host bytes; the last byte sent, for a resend request (FEh)
wire       rx_strobe = h_valid;
wire [7:0] rx_byte   = h_data;
reg  [7:0] last_sent;
always @(posedge clk) if (!rst_n) last_sent <= 8'hAA; else if (f_pop) last_sent <= f_head;

// ---------------------------------------------------------------- command responder
// Queues up to four reply bytes per command.
reg [7:0] q0, q1, q2, q3;
reg [2:0] q_n, q_i;
reg [7:0] pending;                              // command waiting for its argument (0 = none)

always @(posedge clk) begin
    if (!rst_n) begin
        q_n <= 3'd0; q_i <= 3'd0; pending <= 8'h00; leds <= 3'd0;
        resp_push <= 1'b0; f_clear <= 1'b0;
        enabled <= (MOUSE == 0);                // keyboards scan by default after power-up
    end else begin
        resp_push <= 1'b0;
        f_clear   <= 1'b0;
        if (q_i < q_n && !resp_push && f_cnt < 5'd15) begin
            resp_push <= 1'b1;
            resp_byte <= (q_i == 3'd0) ? q0 : (q_i == 3'd1) ? q1 : (q_i == 3'd2) ? q2 : q3;
            q_i <= q_i + 3'd1;
        end
        if (rx_strobe) begin
            q_i <= 3'd0;
            q_n <= 3'd1; q0 <= 8'hFA;           // default: ACK
            if (MOUSE) f_clear <= 1'b1;         // a mouse drops unsent movement on any host byte
            if (pending != 8'h00) begin
                pending <= 8'h00;               // argument byte: just ACK
                if (pending == 8'hED) leds <= rx_byte[2:0];
            end else if (rx_byte == 8'hFE) begin
                q0 <= last_sent;                // resend
            end else if (rx_byte == 8'hFF) begin
                f_clear <= 1'b1;
                enabled <= (MOUSE == 0);
                leds <= 3'd0;                   // a keyboard reset turns its LEDs off
                if (MOUSE) begin q_n <= 3'd3; q1 <= 8'hAA; q2 <= 8'h00; end
                else       begin q_n <= 3'd2; q1 <= 8'hAA; end
            end else if (rx_byte == 8'hF2) begin    // identify
                if (MOUSE) begin q_n <= 3'd2; q1 <= 8'h00; end
                else       begin q_n <= 3'd3; q1 <= 8'hAB; q2 <= 8'h83; end
            end else if (rx_byte == 8'hF4) begin
                enabled <= 1'b1;
            end else if (rx_byte == 8'hF5) begin
                enabled <= 1'b0;
            end else if (rx_byte == 8'hF6) begin
                enabled <= (MOUSE == 0);
            end else if (!MOUSE && rx_byte == 8'hEE) begin
                q0 <= 8'hEE;                    // echo
            end else if (!MOUSE && (rx_byte == 8'hED || rx_byte == 8'hF3 || rx_byte == 8'hF0)) begin
                pending <= rx_byte;             // LEDs / typematic / scan set: argument follows
            end else if (MOUSE && (rx_byte == 8'hE8 || rx_byte == 8'hF3)) begin
                pending <= rx_byte;             // resolution / sample rate: argument follows
            end else if (MOUSE && rx_byte == 8'hE9) begin   // status request
                q_n <= 3'd4; q1 <= 8'h00; q2 <= 8'h02; q3 <= 8'h64;
            end else if (MOUSE && rx_byte == 8'hEB) begin   // read data: an empty packet
                q_n <= 3'd4; q1 <= 8'h08; q2 <= 8'h00; q3 <= 8'h00;
            end
        end
    end
end

endmodule
