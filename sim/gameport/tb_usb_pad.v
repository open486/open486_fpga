// usb_ports against a behavioural low-speed USB gamepad: the SNES pad 0810:E501 as captured on
// a PC 23 Nov 2026 (descriptors, 8-byte reports with report ID 1, DATA0 / DATA1 toggling). Device model from
// sim/usb_kbd/tb_usb_leds.v. Checks: the host enumerates it as a gamepad (dev_type 3) and the pad bits follow
// the reports (d-pad, buttons, L / R, Select / Start).
//   iverilog -g2005 [-DPORT1] -o tbp.vvp tb_usb_pad.v ../../hw/rtl/port/usb_ports.v ../../hw/rtl/port/usbh_*.v
//   vvp tbp.vvp
`timescale 1ns/1ps
module tb_usb_pad;

reg clk = 0, usbclk = 0, rst_n = 0, usbrst_n = 0;
always #10    clk    = ~clk;        // 50 MHz
always #41.5  usbclk = ~usbclk;     // ~12 MHz

reg  dev_oe = 0, dev_dp = 0, dev_dm = 0;
wire dp, dm;
assign dp = dev_oe ? dev_dp : 1'bz;
assign dm = dev_oe ? dev_dm : 1'bz;
pulldown (dp);
pullup   (dm);                      // low-speed device

// the pad on port 2, or with -DPORT1 on port 1
wire [1:0]  typ1, typ2;
wire [11:0] pad;
tri0 xp, xm;                        // the other port: nothing attached
usb_ports up (
    .usbclk(usbclk), .usbrst_n(usbrst_n),
`ifdef PORT1
    .usb1_dp(dp), .usb1_dm(dm), .usb2_dp(xp), .usb2_dm(xm),
`else
    .usb1_dp(xp), .usb1_dm(xm), .usb2_dp(dp), .usb2_dm(dm),
`endif
    .leds(3'd0), .typ1(typ1), .typ2(typ2), .conerr1(), .conerr2(),
    .k_rep(), .k_on(), .k_mod(), .k_1(), .k_2(), .k_3(), .k_4(),
    .m_rep(), .m_on(), .m_btn(), .m_dx(), .m_dy(), .pad(pad), .dbg_wd(), .dbg_diag(), .dbg_conn()
);
`ifdef PORT1
`define HOST up.h1
wire [1:0] dev_type = typ1;
`else
`define HOST up.h2
wire [1:0] dev_type = typ2;
`endif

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

// the pad's configuration descriptor (34 bytes, as read on the PC): config | interface | HID | endpoint
//   09 02 22 00 01 01 00 80 FA | 09 04 00 00 01 03 00 00 00 | 09 21 10 01 21 01 22 59 00 | 07 05 81 03 08 00 0A
reg [63:0] cfg_chunk [0:4];
initial begin
    cfg_chunk[0] = 64'h80_00_01_01_00_22_02_09;
    cfg_chunk[1] = 64'h00_03_01_00_00_04_09_FA;
    cfg_chunk[2] = 64'h01_21_01_10_21_09_00_00;
    cfg_chunk[3] = 64'h08_03_81_05_07_00_59_22;
    cfg_chunk[4] = 64'h00_00_00_00_00_00_0A_00;
end
reg [63:0] pad_report = 64'h00_00_0F_7F_7F_80_80_01;   // 01 80 80 7F 7F 0F 00 00 (first byte in [7:0])
reg        int_tgl = 0;                                 // the interrupt endpoint's data toggle (DATA0 first)
integer    n_reports = 0;

integer desc_i = -1;                // next config chunk to send (-1: send zero-length status)
integer desc_len = 0;               // bytes to send in this data stage: wLength, at most the 34 the descriptor has
integer n_setreport = 0, n_out = 0, n_out_nak = 0;
reg [7:0] last_led = 8'hFF;
reg       nak_next_out = 0;
reg       shift_sent = 0;
reg [7:0] setup [0:7];
integer   k, n0;
reg       verbose = 0;

always begin : device
    rx_packet;
    if (rxn != 0) begin
        case (rxb[0])
        8'h2D: begin                                    // SETUP, then DATA0 with 8 bytes
            rx_packet;
            if (rxn != 11 || rxb[0] !== 8'hC3 || crc16(1, 8) !== { rxb[10], rxb[9] }) begin
                $display("FAIL: bad SETUP data packet (%0d bytes, PID %02x)", rxn, rxb[0]); errors = errors + 1;
            end
            for (k = 0; k < 8; k = k + 1) setup[k] = rxb[1 + k];
            desc_i = (setup[1] == 8'h06) ? 0 : -1;
            desc_len = (setup[1] != 8'h06) ? 0 : ({ setup[7], setup[6] } < 34) ? { setup[7], setup[6] } : 34;
            if (verbose) $display("%0t us: SETUP %02x %02x %02x %02x %02x %02x %02x %02x", $time / 1000000, setup[0], setup[1], setup[2], setup[3], setup[4], setup[5], setup[6], setup[7]);
            if (setup[1] == 8'h09) int_tgl = 0;          // Set_Configuration resets the toggle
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
            if ({ rxb[2][2:0], rxb[1][7] } == 4'd1) begin    // interrupt endpoint 1: the pad always answers
                tx_data(int_tgl ? 8'h4B : 8'hC3, pad_report, 8);
                rx_packet;                              // host ACK
                if (rxn == 1 && rxb[0] === 8'hD2) begin int_tgl = ~int_tgl; n_reports = n_reports + 1; end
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


// glitch check: a held direction / button must not drop out while a report arrives (counted between polls)
integer n_edges = 0; reg [11:0] pad_r = 0;
always @(posedge clk) begin pad_r <= pad; if (pad != pad_r) n_edges = n_edges + 1; end
always @(posedge `HOST.usbclk) if (`HOST.rep && verbose)
    $display("%t report: %0d bytes", $time, `HOST.x_rlen);
task expect_pad(input [11:0] want, input [127:0] what);
    begin
        #10000000; n_edges = 0;
        #20000000;                                      // 30 ms: a few polls
        if (n_edges != 0) begin $display("FAIL %0s: pad changed %0d times while held", what, n_edges); errors = errors + 1; end
        if (pad !== want) begin $display("FAIL %0s: pad %b, want %b", what, pad, want); errors = errors + 1; end
        else $display("ok   %0s: pad %b", what, pad);
    end
endtask
initial begin
    verbose = 1;
    #1000; rst_n = 1; usbrst_n = 1;
    #1500000000;                                        // 1.5 s: attach wait, enumeration, polls
    $display("dev_type %0d, %0d reports ACKed, HID interface subclass %02x protocol %02x", dev_type, n_reports,
             `HOST.uenum.sub, `HOST.uenum.proto);
    if (dev_type !== 2'd3) begin $display("FAIL: not enumerated as a gamepad"); errors = errors + 1; end
    else begin
        expect_pad(12'b0000_0000_0000, "idle");
        pad_report = 64'h00_00_2F_7F_00_80_80_01; expect_pad(12'b1000_1000_0000, "left + A");
        pad_report = 64'h00_31_8F_FF_7F_80_80_01; expect_pad(12'b0001_0001_1011, "down + Y + L + Select + Start");
        pad_report = 64'h00_02_4F_7F_FF_80_80_01; expect_pad(12'b0100_0100_0100, "right + B + R");
    end
    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d)", errors);
    $finish;
end
endmodule
