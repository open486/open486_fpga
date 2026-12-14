// Unit test for usb_mouse's report -> PS/2 packet translator.
// No USB device is attached; HID reports are forced into the USB-domain capture
// registers (dut.cap / dut.cap_tgl) and the PS/2 byte stream is checked.
//   iverilog -g2005-sv -o tb.vvp tb_usb_mouse.v ../../hw/rtl/port/usb_mouse.v && vvp tb.vvp
`timescale 1ns/1ps
module tb_usb_mouse;

reg clk = 0, usbclk = 0, rst_n = 0, usbrst_n = 0;
always #10    clk    = ~clk;        // 50 MHz
always #41.5  usbclk = ~usbclk;     // ~12 MHz

wire       out_valid;
wire [7:0] out_data;
reg        out_ready = 1'b1;
reg        enabled = 1'b1, abort = 1'b0;
reg        hold = 1'b0;             // consumer stalled

usb_mouse dut (
    .clk(clk), .rst_n(rst_n), .usbclk(usbclk), .usbrst_n(usbrst_n),
    .u_rep(1'b0), .u_on(1'b1), .u_btn(8'd0), .u_dx(8'd0), .u_dy(8'd0),
    .enabled(enabled), .abort(abort),
    .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready)
);

always @(posedge clk) out_ready <= !hold && (($random & 3) == 0);

reg [7:0] got [0:255];
integer   ngot = 0;
always @(posedge clk) if (out_valid && out_ready && !abort) begin got[ngot] = out_data; ngot = ngot + 1; end

reg tgl = 0;
task report(input [2:0] btn, input [7:0] dx, input [7:0] dy);
    begin
        force dut.cap     = { btn, dx, dy };
        tgl = ~tgl;
        force dut.cap_tgl = tgl;
        #2000;
    end
endtask

integer errors = 0, pos = 0;
task check_pk(input [23:0] pk, input [127:0] what);
    check_n(pk, what, 1);
endtask
task check_n(input [23:0] pk, input [127:0] what, input last);   // last: no more bytes expected yet
    integer k;
    begin
        #20000;                     // drain
        for (k = 0; k < 3; k = k + 1)
            if (pos + k >= ngot || got[pos + k] !== pk[8*(2-k) +: 8]) begin
                $display("FAIL %0s: byte %0d expected %02x got %02x", what, k, pk[8*(2-k) +: 8],
                         (pos + k < ngot) ? got[pos + k] : 8'hXX);
                errors = errors + 1;
            end
        pos = pos + 3;
        if (last && ngot != pos) begin
            $display("FAIL %0s: %0d bytes, expected %0d", what, ngot, pos);
            errors = errors + 1; pos = ngot;
        end
    end
endtask

initial begin
    #200 rst_n = 1; usbrst_n = 1;
    #200;

    report(3'b000, 8'd5, 8'd3);                 // right 5, down 3 -> PS/2 y = -3
    check_pk(24'h28_05_FD, "move");

    report(3'b001, 8'd0, 8'd0);                 // left button down, no movement
    check_pk(24'h09_00_00, "left down");

    report(3'b001, -8'sd10, -8'sd20);           // left 10, up 20, button held
    check_pk(24'h19_F6_14, "drag");

    report(3'b000, 8'd0, 8'd0);                 // release
    check_pk(24'h08_00_00, "release");

    report(3'b000, 8'd0, 8'd0);                 // no change: nothing sent
    #20000;
    if (ngot != pos) begin $display("FAIL idle: %0d extra bytes", ngot - pos); errors = errors + 1; pos = ngot; end

    // consumer stalled: three reports accumulate into one packet, X saturates at 255
    hold = 1'b1;
    report(3'b000, 8'd127, 8'd1);
    #1000;
    report(3'b000, 8'd127, 8'd1);
    report(3'b000, 8'd127, 8'd1);
    report(3'b000, 8'd127, 8'd1);
    #1000;
    // report 1 became a packet at once (stuck behind the stalled consumer); reports 2-4
    // accumulate behind it: x 381 -> saturates at 255, y -3.
    hold = 1'b0;
    check_n(24'h28_7F_FF, "first of burst", 0);
    check_pk(24'h28_FF_FD, "accumulated, saturated");

    // abort mid-packet: the whole packet is sent again afterwards
    hold = 1'b1;
    report(3'b010, 8'd1, 8'd0);                 // right button + move
    @(posedge clk); hold = 1'b0;
    wait (ngot == pos + 1);                     // first byte out
    @(posedge clk); abort = 1'b1; @(posedge clk); abort = 1'b0;
    pos = ngot;                                 // host discarded the partial packet
    check_pk(24'h0A_01_00, "resent after abort");

    // reporting disabled: movement is dropped, nothing sent
    enabled = 1'b0;
    report(3'b000, 8'd9, 8'd9);
    #20000;
    enabled = 1'b1;
    #20000;
    if (ngot != pos) begin $display("FAIL disabled: %0d bytes sent", ngot - pos); errors = errors + 1; end

    if (errors == 0) $display("PASS"); else $display("FAIL (%0d errors)", errors);
    $finish;
end

endmodule
