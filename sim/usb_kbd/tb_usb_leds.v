// usb_ports + usb_keyboard against a behavioural low-speed USB keyboard: enumeration,
// then the keyboard LEDs (8042 command ED) sent with Set_Report whenever they change.
// The device model decodes the host's packets (NRZI, bit stuffing, CRC16) and answers
// like a boot keyboard. Checks:
//   - after connecting, one Set_Report with the current LEDs (0)
//   - each LED change: exactly one Set_Report, SETUP 21 09 00 02 00 00 01 00, DATA1 { LEDs }
//     in HID order {scroll, caps, num} (PS/2 order is {caps, num, scroll})
//   - a NAKed data stage is retried at a later poll
//   - nothing is sent while the LEDs do not change
//   - LED transfers do not disturb the key state: Left Shift is held all along (one make
//     code, no break from the status stage's zero-length packet)
//   - a keyboard that resets itself (power dip) answers only at address 0 again, with its pull-up on: the host
//     must notice the missing replies, re-enumerate it (no replug) and get its reports again
//   iverilog -g2005 [-DPORT2] -o tb.vvp tb_usb_leds.v ../../hw/rtl/port/usb_keyboard.v ../../hw/rtl/port/usb_ports.v \
//            ../../hw/rtl/port/usbh_*.v
//   vvp tb.vvp
`timescale 1ns/1ps
module tb_usb_leds;

reg clk = 0, usbclk = 0, rst_n = 0, usbrst_n = 0;
always #20    clk    = ~clk;        // 25 MHz (the translator only)
always #41.5  usbclk = ~usbclk;     // ~12 MHz

// ---------------------------------------------------------------- bus
reg  dev_oe = 0, dev_dp = 0, dev_dm = 0;
wire dp, dm;
assign dp = dev_oe ? dev_dp : 1'bz;
assign dm = dev_oe ? dev_dm : 1'bz;
pulldown (dp);                      // host pull-down
pullup   (dm);                      // low-speed device: 1.5k pull-up on D-

reg  [2:0] leds = 3'd0;             // PS/2 order {caps, num, scroll}
wire       out_valid;
wire [7:0] out_data;

// the keyboard on port 1, or with -DPORT2 on port 2 (usb_ports routes its reports to usb_keyboard either way)
tri0 xp, xm;                        // the other port: nothing attached
wire       k_rep, k_on;
wire [7:0] k_mod, k_1, k_2, k_3, k_4;
usb_ports up (
    .usbclk(usbclk), .usbrst_n(usbrst_n),
`ifdef PORT2
    .usb1_dp(xp), .usb1_dm(xm), .usb2_dp(dp), .usb2_dm(dm),
`else
    .usb1_dp(dp), .usb1_dm(dm), .usb2_dp(xp), .usb2_dm(xm),
`endif
    .leds(leds), .typ1(), .typ2(), .conerr1(), .conerr2(),
    .k_rep(k_rep), .k_on(k_on), .k_mod(k_mod), .k_1(k_1), .k_2(k_2), .k_3(k_3), .k_4(k_4),
    .m_rep(), .m_on(), .m_btn(), .m_dx(), .m_dy(), .pad(), .dbg_wd(), .dbg_diag(), .dbg_conn()
);
`ifdef PORT2
`define HOST up.h2
`else
`define HOST up.h1
`endif
usb_keyboard #(.CLK_HZ(25_000_000)) dut (
    .clk(clk), .rst_n(rst_n), .usbclk(usbclk), .usbrst_n(usbrst_n),
    .u_rep(k_rep), .u_on(k_on), .u_mod(k_mod), .u_k1(k_1), .u_k2(k_2), .u_k3(k_3), .u_k4(k_4),
    .out_valid(out_valid), .out_data(out_data), .out_ready(1'b1),
    .pad(12'd0), .pad_kbmode()
);

reg [7:0] got [0:63];
integer   ngot = 0;
always @(posedge clk) if (out_valid) begin got[ngot] = out_data; ngot = ngot + 1; end

// ---------------------------------------------------------------- device model
integer errors = 0;
reg [7:0] rxb [0:31];               // received packet: PID first (SYNC removed)
integer   rxn;                      // 0: only an SE0 (keep-alive EOP / bus reset)

function [15:0] crc16;              // over rxb[from .. to]
    input integer from, to;
    integer i, j; reg [15:0] c;
    begin
        c = 16'hFFFF;
        for (i = from; i <= to; i = i + 1) begin
            c = c ^ rxb[i];
            for (j = 0; j < 8; j = j + 1) c = c[0] ? (c >> 1) ^ 16'hA001 : c >> 1;
        end
        crc16 = ~c;
    end
endfunction


task wclk(input integer n); integer i; begin for (i = 0; i < n; i = i + 1) @(posedge usbclk); end endtask

task rx_packet;
    reg prev, lvl, b, done;
    integer ones, nbits;
    reg [7:0] cur;
    begin
        while (!(dp === 1'b1 && dm === 1'b0) && !(dp === 1'b0 && dm === 1'b0)) @(posedge usbclk);
        rxn = 0;
        if (dp === 1'b0 && dm === 1'b0) begin
            while (!(dp === 1'b0 && dm === 1'b1)) @(posedge usbclk);
        end else begin
            // K: the first SYNC bit. Sample mid-bit, 8 clocks per bit.
            wclk(4);
            prev = 1'b0; ones = 0; nbits = 0; cur = 0; done = 0;
            while (!done) begin
                if (dp === 1'b0 && dm === 1'b0) done = 1;
                else begin
                    lvl = dp;
                    b = (lvl == prev);
                    prev = lvl;
                    if (ones == 6) begin    // stuffed bit
                        if (b) begin $display("FAIL: bit stuffing error"); errors = errors + 1; end
                        ones = 0;
                    end else begin
                        ones = b ? ones + 1 : 0;
                        cur = { b, cur[7:1] };
                        nbits = nbits + 1;
                        if (nbits[2:0] == 3'd0) begin
                            if (nbits == 8) begin
                                if (cur !== 8'h80) begin $display("FAIL: SYNC %02x", cur); errors = errors + 1; end
                            end else begin rxb[rxn] = cur; rxn = rxn + 1; end
                        end
                    end
                    wclk(8);
                end
            end
            while (!(dp === 1'b0 && dm === 1'b1)) @(posedge usbclk);    // EOP done
        end
    end
endtask

// send SYNC + txb[0..n-1] (PID first), NRZI with bit stuffing, then EOP
reg [7:0] txb [0:15];
task tx_packet(input integer n);
    integer i, j, ones;
    reg lvl, b;
    reg [7:0] cur;
    begin
        wclk(40);                       // turnaround, ~5 bit times
        dev_oe = 1; lvl = 1'b0;         // J (dp = 0, dm = 1)
        ones = 0;
        for (i = -1; i < n; i = i + 1) begin
            cur = (i < 0) ? 8'h80 : txb[i];
            for (j = 0; j < 8; j = j + 1) begin
                b = cur[j];
                if (!b) lvl = ~lvl;
                dev_dp = lvl; dev_dm = ~lvl; wclk(8);
                ones = b ? ones + 1 : 0;
                if (ones == 6) begin lvl = ~lvl; dev_dp = lvl; dev_dm = ~lvl; wclk(8); ones = 0; end
            end
        end
        dev_dp = 0; dev_dm = 0; wclk(16);   // SE0
        dev_dp = 0; dev_dm = 1; wclk(8);    // J
        dev_oe = 0;
    end
endtask

task tx_handshake(input [7:0] pid); begin txb[0] = pid; tx_packet(1); end endtask

task tx_data(input [7:0] pid, input [63:0] d, input integer len);    // d: first byte in [7:0]
    integer i; reg [15:0] c;
    begin
        txb[0] = pid;
        for (i = 0; i < len; i = i + 1) begin txb[1 + i] = d[8*i +: 8]; rxb[i] = d[8*i +: 8]; end
        c = (len == 0) ? 16'h0000 : crc16(0, len - 1);
        txb[1 + len] = c[7:0]; txb[2 + len] = c[15:8];
        tx_packet(len + 3);
    end
endtask

// config descriptor (9) + interface (9) + endpoint (7): the host asks for 24 bytes
reg [63:0] cfg_chunk [0:3];
initial begin
    cfg_chunk[0] = 64'hA0_00_01_01_00_19_02_09;   // config: 09 02 19 00 01 01 00 A0 (25 bytes)
    cfg_chunk[1] = 64'h01_03_01_00_00_04_09_32;   // 32 | interface: 09 04 00 00 01 03 01
    cfg_chunk[2] = 64'h00_08_03_81_05_07_00_01;   // 01 00 | endpoint: 07 05 81 03 08 00
    cfg_chunk[3] = 64'h00_00_00_00_00_00_00_0A;   // 0A (bInterval 10 ms)
end

integer desc_i = -1;                // next config chunk to send (-1: send zero-length status)
integer desc_len = 0;               // bytes to send in this data stage: wLength, at most the 25 the descriptor has
integer n_setreport = 0, n_out = 0, n_out_nak = 0;
reg [7:0] last_led = 8'hFF;
reg       nak_next_out = 0;
reg       shift_sent = 0;
reg [7:0] setup [0:7];
reg       int_tgl = 0;          // the interrupt endpoint's data toggle
integer   k, n0;
reg       verbose = 0;
reg       dead = 0;                 // reset keyboard: ignores everything not sent to address 0
integer   n_revive = 0;

always begin : device
    rx_packet;
    if (rxn != 0 && dead && rxn >= 2 && rxb[1][6:0] != 7'd0) begin
        if (rxb[0] == 8'h2D || rxb[0] == 8'hE1) rx_packet;      // its data packet: ignored too
    end else if (rxn != 0) begin
        if (dead) begin dead = 0; n_revive = n_revive + 1; shift_sent = 0;
                        $display("%0t us: reset keyboard addressed at 0 again", $time / 1000000); end
        case (rxb[0])
        8'h2D: begin                                    // SETUP, then DATA0 with 8 bytes
            rx_packet;
            if (rxn != 11 || rxb[0] !== 8'hC3 || crc16(1, 8) !== { rxb[10], rxb[9] }) begin
                $display("FAIL: bad SETUP data packet (%0d bytes, PID %02x)", rxn, rxb[0]); errors = errors + 1;
            end
            for (k = 0; k < 8; k = k + 1) setup[k] = rxb[1 + k];
            desc_i = (setup[1] == 8'h06) ? 0 : -1;
            if (setup[1] == 8'h09 && setup[0] == 8'h00) int_tgl = 0;   // Set_Configuration resets the toggle
            desc_len = (setup[1] != 8'h06) ? 0 : ({ setup[7], setup[6] } < 25) ? { setup[7], setup[6] } : 25;
            if (setup[0] == 8'h21 && setup[1] == 8'h09) begin
                n_setreport = n_setreport + 1;
                if ({ setup[0], setup[1], setup[2], setup[3], setup[4], setup[5], setup[6], setup[7] }
                        !== 64'h21_09_00_02_00_00_01_00) begin
                    $display("FAIL: Set_Report SETUP %02x %02x %02x %02x %02x %02x %02x %02x", setup[0], setup[1],
                             setup[2], setup[3], setup[4], setup[5], setup[6], setup[7]); errors = errors + 1;
                end
            end
            tx_handshake(8'hD2);
        end
        8'hE1: begin                                    // OUT, then DATA1 with the LED byte
            rx_packet;
            if (rxn == 3 && rxb[0] === 8'h4B && rxb[1] === 8'h00 && rxb[2] === 8'h00) begin
                tx_handshake(8'hD2);                    // a control read's status stage (zero-length DATA1)
            end else begin
            n_out = n_out + 1;
            if (verbose || rxn != 4) begin
                $write("%0t us: OUT data:", $time / 1000000);
                for (k = 0; k < rxn; k = k + 1) $write(" %02x", rxb[k]);
                $write("\n");
            end
            if (rxn != 4 || rxb[0] !== 8'h4B || crc16(1, 1) !== { rxb[3], rxb[2] }) begin
                $display("FAIL: bad OUT data packet (%0d bytes, PID %02x)", rxn, rxb[0]); errors = errors + 1;
            end
            if (nak_next_out) begin nak_next_out = 0; n_out_nak = n_out_nak + 1; tx_handshake(8'h5A); end
            else begin last_led = rxb[1]; tx_handshake(8'hD2); end
            end
        end
        8'h69: begin                                    // IN
            if ({ rxb[2][2:0], rxb[1][7] } == 4'd1) begin    // interrupt endpoint 1
                if (!shift_sent && `HOST.typ == 2'd1) begin  // one report: Left Shift held
                    shift_sent = 1;
                    tx_data(int_tgl ? 8'h4B : 8'hC3, 64'h02, 8);   // DATA0 first after Set_Configuration
                    rx_packet;                          // host ACK
                    if (rxn == 1 && rxb[0] === 8'hD2) int_tgl = ~int_tgl;
                end else tx_handshake(8'h5A);           // NAK: nothing new
            end else if (desc_i >= 0 && desc_i * 8 < desc_len) begin     // a short last packet ends the data stage
                tx_data(desc_i[0] ? 8'hC3 : 8'h4B, cfg_chunk[desc_i], (desc_len - desc_i * 8 < 8) ? desc_len - desc_i * 8 : 8);
                desc_i = desc_i + 1;
                rx_packet;
            end else begin
                tx_data(8'h4B, 64'h0, 0);               // zero-length status
                rx_packet;
                if (rxn != 1 || rxb[0] !== 8'hD2) begin $display("FAIL: no ACK after status"); errors = errors + 1; end
            end
        end
        default: begin $display("FAIL: unexpected PID %02x", rxb[0]); errors = errors + 1; end
        endcase
    end
end

// ---------------------------------------------------------------- test
task expect_led(input [2:0] ps2, input [7:0] hid);
    integer m0;
    begin
        m0 = n_setreport;
        leds = ps2;
        #30_000_000;                                    // 30 ms: a few polls
        if (n_setreport != m0 + 1 || last_led !== hid) begin
            $display("FAIL: LEDs %b: %0d Set_Reports, last byte %02x (expected 1, %02x)", ps2, n_setreport - m0, last_led, hid);
            errors = errors + 1;
        end else $display("LEDs %b -> Set_Report %02x", ps2, hid);
    end
endtask

initial begin
    verbose = $test$plusargs("verbose");
    #1000 rst_n = 1; usbrst_n = 1;
    wait (`HOST.typ == 2'd1);
    $display("%0t us: keyboard detected", $time / 1000000);
    #80_000_000;                    // second bus reset, address, configuration
    if (n_setreport != 1 || last_led !== 8'h00) begin
        $display("FAIL: after connecting: %0d Set_Reports, LEDs %02x (expected 1, 00)", n_setreport, last_led); errors = errors + 1;
    end else $display("after connecting: Set_Report 00");
    expect_led(3'b010, 8'h01);      // Num Lock
    expect_led(3'b100, 8'h02);      // Caps Lock (its CRC has a stuffed bit before a byte's last bit)
    expect_led(3'b001, 8'h04);      // Scroll Lock
    expect_led(3'b111, 8'h07);
    expect_led(3'b000, 8'h00);
    expect_led(3'b011, 8'h05);
    expect_led(3'b101, 8'h06);
    expect_led(3'b110, 8'h03);
    expect_led(3'b111, 8'h07);
    // a NAKed data stage: given up, sent again at a later poll
    nak_next_out = 1;
    n0 = n_out;
    leds = 3'b100;
    #40_000_000;
    if (n_out_nak != 1 || n_out != n0 + 2 || last_led !== 8'h02) begin
        $display("FAIL: NAK retry: %0d OUTs, %0d NAKed, last %02x", n_out - n0, n_out_nak, last_led); errors = errors + 1;
    end else $display("LEDs 100 -> NAK, then Set_Report 02 at a later poll");
    // nothing while unchanged
    n0 = n_setreport;
    #50_000_000;
    if (n_setreport != n0) begin $display("FAIL: %0d Set_Reports with no change", n_setreport - n0); errors = errors + 1; end
    // the key state: Left Shift make (12), nothing else
    if (ngot != 1 || got[0] !== 8'h12) begin
        $display("FAIL: PS/2 bytes: %0d (first %02x), expected only 12 (Left Shift make)", ngot, got[0]); errors = errors + 1;
    end else $display("key state undisturbed (Left Shift make only)");
    // the keyboard resets itself: no replies at address 1; it must be enumerated again and report again
    n0 = n_setreport;
    dead = 1;
    $display("%0t us: keyboard resets (answers only address 0)", $time / 1000000);
    #1_500_000_000;
    if (dead || n_revive != 1 || n_setreport == n0 || `HOST.typ != 2'd1) begin
        $display("FAIL: reset keyboard not recovered (still dead %0d, revived %0d, Set_Reports %0d, typ %0d)",
                 dead, n_revive, n_setreport - n0, `HOST.typ); errors = errors + 1;
    end else if (ngot != 4 || got[1] !== 8'hF0 || got[2] !== 8'h12 || got[3] !== 8'h12) begin
        $display("FAIL: after the keyboard reset: %0d PS/2 bytes (expected 12 F0 12 12)", ngot); errors = errors + 1;
    end else $display("reset keyboard re-enumerated without a replug; Shift released, then reported again");
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d errors)", errors);
    $finish;
end

initial begin #3_000_000_000; $display("RESULT: FAIL (timeout)"); $finish; end

endmodule
