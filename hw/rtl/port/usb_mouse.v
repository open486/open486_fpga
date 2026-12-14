// USB mouse -> PS/2 mouse packets.
//
// usb_ports routes the reports of a USB mouse on either port here (usbclk domain): the HID
// boot-protocol mouse state, buttons and signed 8-bit dx / dy per report. Each report
// crosses to clk with a toggle handshake (fields are stable until the next report,
// >= 1 ms later, as in usb_keyboard).
//
// Movement is accumulated (saturating at the PS/2 9-bit range) and sent as a standard
// 3-byte PS/2 packet whenever there is new movement or a button change and the device
// queue is free:
//   byte 0: Yovf Xovf Ysign Xsign 1 Middle Right Left
//   byte 1: X (low 8 bits of 9-bit two's complement)
//   byte 2: Y (PS/2 Y is positive UP; USB dy is positive down, so it is negated)
// The three bytes go out in consecutive pushes. If ps2_device flushes its queue (the host
// sent a command), `abort` restarts the current packet so the host never sees half of one.
module usb_mouse (
    input               clk,
    input               rst_n,

    input               usbclk,         // 12 MHz
    input               usbrst_n,       // synchronous to usbclk
    input               u_rep,          // usbclk domain (usb_ports): a mouse report, u_* valid while 1
    input               u_on,           // usbclk domain: a mouse is attached (either port)
    input       [7:0]   u_btn, u_dx, u_dy,

    input               enabled,        // ps2_device: host enabled reporting (F4)
    input               abort,          // ps2_device flushed its queue
    output reg          out_valid,
    output reg  [7:0]   out_data,
    input               out_ready
);

// ---------------------------------------------------------------- report capture (usbclk)
reg [18:0] cap;                         // {btn[2:0], dx, dy}
reg        cap_tgl;
always @(posedge usbclk) begin
    if (!usbrst_n) begin
        cap <= 19'd0; cap_tgl <= 1'b0;
    end else if (u_rep) begin
        cap     <= { u_btn[2:0], u_dx, u_dy };
        cap_tgl <= ~cap_tgl;
    end else if (!u_on && cap[18:16] != 3'd0) begin
        cap     <= 19'd0;               // unplugged: release the buttons
        cap_tgl <= ~cap_tgl;
    end
end

// ---------------------------------------------------------------- crossing (clk)
reg [2:0]  tgl_s;
reg        new_rep;
reg [18:0] rep;
always @(posedge clk) begin
    if (!rst_n) begin
        tgl_s <= 3'd0; new_rep <= 1'b0; rep <= 19'd0;
    end else begin
        tgl_s   <= { tgl_s[1:0], cap_tgl };
        new_rep <= tgl_s[2] ^ tgl_s[1];
        if (tgl_s[2] ^ tgl_s[1]) rep <= cap;    // cap stable since well before the toggle arrived
    end
end

// ---------------------------------------------------------------- accumulate + packetize
function signed [9:0] sat9(input signed [10:0] v);     // clamp to -256..255
    sat9 = (v > 11'sd255) ? 10'sd255 : (v < -11'sd256) ? -10'sd256 : v[9:0];
endfunction

reg signed [9:0] acc_x, acc_y;          // PS/2 orientation (Y up)
reg        [2:0] btn, sent_btn;
reg              dirty;                 // something to report
reg        [1:0] idx;                   // packet byte being pushed
reg              busy;
reg        [7:0] pk0, pk1, pk2;

wire signed [10:0] rdx = { {3{rep[15]}}, rep[15:8] };
wire signed [10:0] rdy = { {3{rep[7]}},  rep[7:0] };

always @(posedge clk) begin
    if (!rst_n) begin
        acc_x <= 10'sd0; acc_y <= 10'sd0; btn <= 3'd0; sent_btn <= 3'd0;
        dirty <= 1'b0; busy <= 1'b0; idx <= 2'd0; out_valid <= 1'b0; out_data <= 8'd0;
    end else begin
        // new USB report: add movement (before any packet snapshot below takes it)
        if (new_rep) begin
            acc_x <= sat9(acc_x + rdx);
            acc_y <= sat9(acc_y - rdy);
            btn   <= rep[18:16];
            dirty <= 1'b1;
        end

        if (!enabled) begin             // reporting off: forget pending movement
            busy <= 1'b0; out_valid <= 1'b0; dirty <= 1'b0;
            acc_x <= 10'sd0; acc_y <= 10'sd0;
        end else if (abort) begin       // queue flushed mid-packet: resend this packet whole
            idx <= 2'd0; out_valid <= 1'b0;
        end else if (busy) begin
            if (out_valid && out_ready) begin
                out_valid <= 1'b0;
                if (idx == 2'd2) busy <= 1'b0;
                else idx <= idx + 2'd1;
            end else if (!out_valid) begin
                out_valid <= 1'b1;
                out_data  <= (idx == 2'd0) ? pk0 : (idx == 2'd1) ? pk1 : pk2;
            end
        end else if (dirty && !new_rep && (acc_x != 10'sd0 || acc_y != 10'sd0 || btn != sent_btn)) begin
            pk0 <= { 2'b00, acc_y[9], acc_x[9], 1'b1, btn[2], btn[1], btn[0] };
            pk1 <= acc_x[7:0];
            pk2 <= acc_y[7:0];
            sent_btn <= btn;
            acc_x <= 10'sd0; acc_y <= 10'sd0;
            dirty <= 1'b0;
            busy <= 1'b1; idx <= 2'd0;
        end else if (!new_rep) begin
            dirty <= 1'b0;
        end
    end
end

endmodule
