// Unit test for usb_keyboard's report -> scan code set 2 translator.
// No USB device is attached; HID reports are forced into the USB-domain capture
// registers (dut.cap / dut.cap_tgl) and the PS/2 byte stream is checked.
//   iverilog -g2005 -o tb.vvp tb_usb_keyboard.v ../../hw/rtl/port/usb_keyboard.v && vvp tb.vvp
`timescale 1ns/1ps
module tb_usb_keyboard;

reg clk = 0, usbclk = 0, rst_n = 0, usbrst_n = 0;
always #10    clk    = ~clk;        // 50 MHz
always #41.5  usbclk = ~usbclk;     // ~12 MHz

wire       out_valid;
wire [7:0] out_data;
reg        out_ready = 1'b1;

// CLK_HZ scaled down so the typematic delays are short: delay 100 us, rate 20 us
usb_keyboard #(.CLK_HZ(1_000_000), .REPEAT_DELAY_MS(5), .REPEAT_RATE_MS(1)) dut (
    .clk(clk), .rst_n(rst_n), .usbclk(usbclk), .usbrst_n(usbrst_n),
    .u_rep(1'b0), .u_on(1'b1), .u_mod(8'd0), .u_k1(8'd0), .u_k2(8'd0), .u_k3(8'd0), .u_k4(8'd0),
    .out_valid(out_valid), .out_data(out_data), .out_ready(out_ready),
    .pad(12'd0), .pad_kbmode()
);

// slow consumer: accept a byte every few cycles
always @(posedge clk) out_ready <= ($random & 3) == 0;

reg [7:0] got [0:255];
integer   ngot = 0;
always @(posedge clk) if (out_valid && out_ready) begin got[ngot] = out_data; ngot = ngot + 1; end

reg tgl = 0;
task report(input [7:0] mods, input [7:0] k1, input [7:0] k2);
    begin
        force dut.cap     = { mods, k1, k2, 16'd0 };
        tgl = ~tgl;
        force dut.cap_tgl = tgl;
        #20000;                     // 20 us: let it translate and drain
    end
endtask

integer errors = 0, pos = 0;
task expect(input integer n, input [63:0] bytes);
    integer k;
    begin
        for (k = 0; k < n; k = k + 1) begin
            if (pos + k >= ngot || got[pos + k] !== bytes[8*(n-1-k) +: 8]) begin
                $display("FAIL at byte %0d: expected %02x, got %02x", pos + k, bytes[8*(n-1-k) +: 8],
                         (pos + k < ngot) ? got[pos + k] : 8'hXX);
                errors = errors + 1;
            end
        end
        pos = pos + n;
        if (ngot != pos) begin
            $display("FAIL: %0d bytes so far, expected %0d", ngot, pos);
            errors = errors + 1;
            pos = ngot;
        end
    end
endtask

initial begin
    #200 rst_n = 1; usbrst_n = 1;
    #1000;
    report(8'h00, 8'h04, 8'h00); expect(1, 64'h1C);                 // a
    report(8'h02, 8'h04, 8'h00); expect(1, 64'h12);                 // + left shift
    report(8'h02, 8'h00, 8'h00); expect(2, 64'hF01C);               // release a
    report(8'h00, 8'h00, 8'h00); expect(2, 64'hF012);               // release shift
    report(8'h00, 8'h52, 8'h00); expect(2, 64'hE075);               // up arrow
    report(8'h00, 8'h52, 8'h28); expect(1, 64'h5A);                 // + enter
    report(8'h00, 8'h00, 8'h00); expect(5, 64'hE0F075F05A);         // release both
    report(8'h40, 8'h00, 8'h00); expect(2, 64'hE011);               // right alt
    report(8'h00, 8'h00, 8'h00); expect(3, 64'hE0F011);
    report(8'h00, 8'h46, 8'h00); expect(4, 64'hE012E07C);           // print screen
    report(8'h00, 8'h00, 8'h00); expect(6, 64'hE0F07CE0F012);
    report(8'h00, 8'h48, 8'h00); expect(8, 64'hE11477E1F014F077);   // pause: make only
    report(8'h00, 8'h00, 8'h00); expect(0, 64'h0);
    report(8'h00, 8'h00, 8'h4E); expect(2, 64'hE07A);               // page down (extended)
    report(8'h00, 8'h00, 8'h00); expect(3, 64'hE0F07A);
    report(8'h00, 8'h01, 8'h01); expect(0, 64'h0);                  // rollover: ignored
    // typematic: hold b; 1 make, then repeats every 20 us after 100 us
    report(8'h00, 8'h05, 8'h00);
    #200000;
    report(8'h00, 8'h00, 8'h00);
    $display("held b: %0d bytes", ngot - pos);
    if (got[pos] !== 8'h32 || got[ngot-2] !== 8'hF0 || got[ngot-1] !== 8'h32 || ngot - pos < 8) begin
        $display("FAIL: typematic sequence");
        errors = errors + 1;
    end
    if (errors == 0) $display("RESULT: PASS");
    else             $display("RESULT: FAIL (%0d errors)", errors);
    $finish;
end

endmodule
