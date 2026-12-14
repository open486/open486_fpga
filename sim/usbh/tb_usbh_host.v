// usbh_host (our own USB HID host) against a behavioural low-speed device that can be changed between phases.
// Spec: core3-work/runs/usbhost_spec.md, step S2. Checks:
//   A  a composite mouse: a vendor interface (with its own IN endpoint) before the HID boot mouse on interface 1,
//      endpoint 3, bInterval 4. The exact requests in order (device descriptor 8 at address 0, SET_ADDRESS 1,
//      configuration 255, SET_CONFIGURATION 2, SET_PROTOCOL boot and SET_IDLE 0 on interface 1); one NAK in the
//      device-descriptor data stage; SET_IDLE stalled (allowed); typ = mouse; polls of endpoint 3 at 8 ms
//      (bInterval below 8 is raised to 8); a 4-byte report gives buttons / dx / dy (valid with the report pulse); the same
//      report resent with the old toggle (its ACK lost) is not reported twice; NAKs are not reports.
//   B  detach: typ 0 within a few ms; attach a device with only a mass-storage interface: unsupported, conerr, no
//      polls.
//   C  detach, attach a full-speed device (D+ pull-up): conerr, the host sends nothing.
//   D  detach, attach a device that never answers: no type; then it starts answering (as a keyboard, interface 0)
//      and is enumerated after the retry wait without a replug.
//   iverilog -g2005 -o t.vvp tb_usbh_host.v ../../hw/rtl/port/usbh_*.v && vvp t.vvp
`timescale 1ns/1ps
module tb_usbh_host;

reg usbclk = 0, usbrst_n = 0;
always #41.5 usbclk = ~usbclk;      // ~12 MHz

// the device: pull-up on D- (low speed) or D+ (full speed) while attached; the host's pull-downs otherwise
reg  attached = 0, fs = 0;
reg  dev_oe = 0, dev_dp = 0, dev_dm = 0;
wire dp, dm;
assign dp = dev_oe ? dev_dp : 1'bz;
assign dm = dev_oe ? dev_dm : 1'bz;
assign (pull1, pull0) dp = attached && fs;
assign (pull1, pull0) dm = attached && !fs;

wire [1:0]  typ;
wire        report, conerr;
wire [7:0]  kmod, k1, k2, k3, k4, mbtn;
wire signed [7:0] mdx, mdy;
usbh_host dut (
    .usbclk(usbclk), .usbrst_n(usbrst_n), .usb_dm(dm), .usb_dp(dp), .kbd_leds(3'd0),
    .typ(typ), .report(report), .conerr(conerr),
    .key_modifiers(kmod), .key1(k1), .key2(k2), .key3(k3), .key4(k4),
    .mouse_btn(mbtn), .mouse_dx(mdx), .mouse_dy(mdy),
    .game_l(), .game_r(), .game_u(), .game_d(), .game_a(), .game_b(), .game_x(), .game_y(),
    .game_sel(), .game_sta(), .game_lb(), .game_rb(), .dbg_pc(), .dbg_connected()
);

integer errors = 0;
task fail(input [8*72-1:0] what); begin $display("FAIL: %0s", what); errors = errors + 1; end endtask

// ---------------------------------------------------------------- wire level (as in tb_usb_pad.v)
reg [7:0] rxb [0:31];
integer   rxn;
reg [7:0] txb [0:31];
function [15:0] crc16x(input integer from, input integer to, input integer tx);
    integer i, j; reg [15:0] c;
    begin
        c = 16'hFFFF;
        for (i = from; i <= to; i = i + 1) begin
            c = c ^ (tx ? txb[i] : rxb[i]);
            for (j = 0; j < 8; j = j + 1) c = c[0] ? (c >> 1) ^ 16'hA001 : c >> 1;
        end
        crc16x = ~c;
    end
endfunction
task wclk(input integer n); integer i; begin for (i = 0; i < n; i = i + 1) @(posedge usbclk); end endtask
// (the test sequence has its own: Verilog tasks share their variables between callers)
task tw(input integer n); integer j; begin for (j = 0; j < n; j = j + 1) @(posedge usbclk); end endtask
task detach; begin attached = 0; tw(12000 * 5); end endtask

integer n_pkts = 0;                 // packets seen from the host (not keep-alives)
task rx_packet;
    reg prev, lvl, b, done;
    integer ones, nbits;
    reg [7:0] cur;
    begin
        while (!(dp === 1'b1 && dm === 1'b0) && !(dp === 1'b0 && dm === 1'b0)) @(posedge usbclk);
        rxn = 0;
        if (dp === 1'b0 && dm === 1'b0) begin
            while (!(dp === 1'b0 && dm === 1'b1) && attached) @(posedge usbclk);
            if (!attached) wclk(1);
        end else begin
            n_pkts = n_pkts + 1;
            wclk(4);
            prev = 1'b0; ones = 0; nbits = 0; cur = 0; done = 0;
            while (!done) begin
                if (dp === 1'b0 && dm === 1'b0) done = 1;
                else begin
                    lvl = dp; b = (lvl == prev); prev = lvl;
                    if (ones == 6) begin if (b) fail("stuffing"); ones = 0; end
                    else begin
                        ones = b ? ones + 1 : 0; cur = { b, cur[7:1] }; nbits = nbits + 1;
                        if (nbits[2:0] == 3'd0) begin
                            if (nbits == 8) begin if (cur !== 8'h80) fail("SYNC"); end
                            else begin rxb[rxn] = cur; rxn = rxn + 1; end
                        end
                    end
                    wclk(8);
                end
            end
            while (!(dp === 1'b0 && dm === 1'b1)) @(posedge usbclk);
        end
    end
endtask
task tx_packet(input integer n);
    integer i, j, ones; reg lvl, b; reg [7:0] cur;
    begin
        wclk(30);
        dev_oe = 1; lvl = 1'b0; ones = 0;
        for (i = -1; i < n; i = i + 1) begin
            cur = (i < 0) ? 8'h80 : txb[i];
            for (j = 0; j < 8; j = j + 1) begin
                b = cur[j]; if (!b) lvl = ~lvl;
                dev_dp = lvl; dev_dm = ~lvl; wclk(8);
                ones = b ? ones + 1 : 0;
                if (ones == 6) begin lvl = ~lvl; dev_dp = lvl; dev_dm = ~lvl; wclk(8); ones = 0; end
            end
        end
        dev_dp = 0; dev_dm = 0; wclk(16);
        dev_dp = 0; dev_dm = 1; wclk(8);
        dev_oe = 0;
    end
endtask
task tx_hs(input [7:0] pid); begin txb[0] = pid; tx_packet(1); end endtask
task tx_dat(input tg, input integer len);           // txb[1 .. len] already set
    reg [15:0] c;
    begin
        txb[0] = tg ? 8'h4B : 8'hC3;
        c = crc16x(1, len, 1);
        txb[1 + len] = c[7:0]; txb[2 + len] = c[15:8];
        tx_packet(len + 3);
    end
endtask

// ---------------------------------------------------------------- device model
// mode 0: composite mouse (phase A), 1: mass storage only (B), 2: silent (D, until mode changes), 3: keyboard (D)
integer   mode = 0;
reg [7:0] cfg [0:63];
integer   cfglen;
reg [6:0] addr = 0, addr_next = 0;
reg [7:0] setup [0:7];
reg [63:0] setups [0:15];           // the requests seen (first 8 bytes, setup[0] in [63:56])
integer   nsetup = 0;
integer   dlen, dsent;              // control read data stage
reg       ctog;                     // its next toggle
integer   nak_dev8 = 0;             // NAK this many data-stage INs of the next device-descriptor read
reg       int_tgl = 0;
integer   n_polls = 0, n_ep_bad = 0, last_poll = 0, poll_gap = 0, n_nak_int = 0;
reg [31:0] rep_q [0:7];             // reports to send (4 bytes, byte 0 in [7:0]); rep_n queued
integer   rep_n = 0, rep_i = 0;
reg       lose_ack = 0;             // resend the next report with the same toggle (its ACK "lost")
integer   ep_int = 3;

task load_cfg;
    integer i;
    begin
        for (i = 0; i < 64; i = i + 1) cfg[i] = 8'h00;
        if (mode == 0) begin
            // config 2: vendor interface 0 (EP 82 interrupt), HID boot mouse interface 1 (EP 83 interrupt, 4 ms)
            { cfg[0], cfg[1], cfg[2], cfg[3], cfg[4], cfg[5], cfg[6], cfg[7], cfg[8] } =
                72'h09_02_3B_00_02_02_00_A0_32;
            { cfg[9], cfg[10], cfg[11], cfg[12], cfg[13], cfg[14], cfg[15], cfg[16], cfg[17] } =
                72'h09_04_00_00_01_FF_00_00_00;
            { cfg[18], cfg[19], cfg[20], cfg[21], cfg[22], cfg[23], cfg[24] } = 56'h07_05_82_03_08_00_01;
            { cfg[25], cfg[26], cfg[27], cfg[28], cfg[29], cfg[30], cfg[31], cfg[32], cfg[33] } =
                72'h09_04_01_00_02_03_01_02_00;
            { cfg[34], cfg[35], cfg[36], cfg[37], cfg[38], cfg[39], cfg[40], cfg[41], cfg[42] } =
                72'h09_21_11_01_00_01_22_34_00;
            { cfg[43], cfg[44], cfg[45], cfg[46], cfg[47], cfg[48], cfg[49] } = 56'h07_05_03_03_08_00_04;   // OUT 3
            { cfg[50], cfg[51], cfg[52], cfg[53], cfg[54], cfg[55], cfg[56] } = 56'h07_05_83_03_08_00_04;   // IN 3
            cfglen = 57;
            cfg[2] = 57;
        end else if (mode == 1) begin
            { cfg[0], cfg[1], cfg[2], cfg[3], cfg[4], cfg[5], cfg[6], cfg[7], cfg[8] } =
                72'h09_02_20_00_01_01_00_80_32;
            { cfg[9], cfg[10], cfg[11], cfg[12], cfg[13], cfg[14], cfg[15], cfg[16], cfg[17] } =
                72'h09_04_00_00_02_08_06_50_00;
            { cfg[18], cfg[19], cfg[20], cfg[21], cfg[22], cfg[23], cfg[24] } = 56'h07_05_81_02_08_00_00;
            { cfg[25], cfg[26], cfg[27], cfg[28], cfg[29], cfg[30], cfg[31] } = 56'h07_05_02_02_08_00_00;
            cfglen = 32;
        end else begin
            // keyboard, interface 0, EP 81, 10 ms
            { cfg[0], cfg[1], cfg[2], cfg[3], cfg[4], cfg[5], cfg[6], cfg[7], cfg[8] } =
                72'h09_02_22_00_01_01_00_A0_32;
            { cfg[9], cfg[10], cfg[11], cfg[12], cfg[13], cfg[14], cfg[15], cfg[16], cfg[17] } =
                72'h09_04_00_00_01_03_01_01_00;
            { cfg[18], cfg[19], cfg[20], cfg[21], cfg[22], cfg[23], cfg[24], cfg[25], cfg[26] } =
                72'h09_21_11_01_00_01_22_3F_00;
            { cfg[27], cfg[28], cfg[29], cfg[30], cfg[31], cfg[32], cfg[33] } = 56'h07_05_81_03_08_00_0A;
            cfglen = 34;
        end
    end
endtask

// the device descriptor (only its first 8 bytes are read)
reg [63:0] devd = 64'h08_00_00_00_01_10_01_12;          // 12 01 10 01 00 00 00 08

integer   k, n;
reg [6:0] ta; reg [3:0] te;
always begin : device
    rx_packet;
    if (rxn == 0) begin
        if (!attached) begin addr = 0; addr_next = 0; end
    end else if (attached && mode != 2) begin
        ta = rxb[1][6:0]; te = { rxb[2][2:0], rxb[1][7] };
        case (rxb[0])
        8'h2D: begin
            rx_packet;
            if (ta == addr) begin
                if (rxn != 11 || rxb[0] !== 8'hC3 || crc16x(1, 8, 0) !== { rxb[10], rxb[9] }) fail("SETUP data packet");
                for (k = 0; k < 8; k = k + 1) setup[k] = rxb[1 + k];
                if (nsetup < 16) setups[nsetup] = { setup[0], setup[1], setup[2], setup[3], setup[4], setup[5], setup[6], setup[7] };
                nsetup = nsetup + 1;
                dsent = 0; ctog = 1;
                dlen = 0;
                if (setup[1] == 8'h06 && setup[3] == 8'h01) dlen = { setup[7], setup[6] } < 18 ? { setup[7], setup[6] } : 18;
                if (setup[1] == 8'h06 && setup[3] == 8'h02) dlen = { setup[7], setup[6] } < cfglen ? { setup[7], setup[6] } : cfglen;
                if (setup[1] == 8'h09 && setup[0] == 8'h00) int_tgl = 0;
                tx_hs(8'hD2);
            end
        end
        8'hE1: begin
            rx_packet;
            if (ta == addr && te == 0) tx_hs(8'hD2);    // the status stage of a control read
        end
        8'h69: if (ta == addr) begin
            if (te == 0) begin
                if (dsent < dlen && setup[3] == 8'h01 && nak_dev8 > 0) begin nak_dev8 = nak_dev8 - 1; tx_hs(8'h5A); end
                else if (dsent < dlen) begin
                    n = (dlen - dsent < 8) ? dlen - dsent : 8;
                    for (k = 0; k < n; k = k + 1) txb[1 + k] = setup[3] == 8'h01 ? devd[8 * (dsent + k) +: 8] : cfg[dsent + k];
                    tx_dat(ctog, n);
                    rx_packet;
                    if (rxn == 1 && rxb[0] === 8'hD2) begin dsent = dsent + n; ctog = ~ctog; end
                    else fail("no ACK of a control IN");
                end else if (setup[0] == 8'h21 && setup[1] == 8'h0A && mode == 0) tx_hs(8'h1E);   // SET_IDLE: STALL
                else begin
                    tx_dat(1'b1, 0);
                    rx_packet;
                    if (rxn == 1 && rxb[0] === 8'hD2) begin if (setup[1] == 8'h05) addr = setup[2][6:0]; end
                    else fail("no ACK after the status stage");
                end
            end else begin
                n_polls = n_polls + 1;
                if (te != ep_int) n_ep_bad = n_ep_bad + 1;
                poll_gap = ($time - last_poll) / 1000000; last_poll = $time;
                if (rep_i < rep_n) begin
                    for (k = 0; k < 8; k = k + 1) txb[1 + k] = k < 4 ? rep_q[rep_i][8 * k +: 8] : 8'h00;
                    tx_dat(int_tgl, mode == 3 ? 8 : 4);
                    rx_packet;
                    if (rxn == 1 && rxb[0] === 8'hD2) begin
                        if (lose_ack) lose_ack = 0;     // the device missed the ACK: same data, same toggle again
                        else begin int_tgl = ~int_tgl; rep_i = rep_i + 1; end
                    end
                end else begin n_nak_int = n_nak_int + 1; tx_hs(8'h5A); end
            end
        end
        default: ;
        endcase
    end
end

// reports seen by the host
integer n_rep = 0;
reg [7:0] r_btn; reg signed [7:0] r_dx, r_dy; reg [7:0] r_k1;
always @(posedge usbclk) begin
    if (report) begin n_rep = n_rep + 1; r_btn = mbtn; r_dx = mdx; r_dy = mdy; r_k1 = k1; end
end



// ---------------------------------------------------------------- test
integer t0;
initial begin
    #1000; usbrst_n = 1;

    // ---- A: composite mouse
    mode = 0; load_cfg; nak_dev8 = 1; ep_int = 3;
    rep_q[0] = 32'h00_FB_05_01; rep_q[1] = 32'h00_02_FE_00; rep_n = 0;
    fs = 0; attached = 1;
    t0 = $time;
    wait (typ != 0 || $time - t0 > 400_000_000);
    if (typ !== 2'd2) fail("A: not a mouse");
    if (nsetup != 6) begin $display("  %0d requests", nsetup); fail("A: request count"); end
    if (setups[0] !== 64'h80_06_00_01_00_00_08_00) fail("A: device descriptor request");
    if (setups[1] !== 64'h00_05_01_00_00_00_00_00) fail("A: SET_ADDRESS");
    if (setups[2] !== 64'h80_06_00_02_00_00_FF_00) fail("A: configuration request");
    if (setups[3] !== 64'h00_09_02_00_00_00_00_00) fail("A: SET_CONFIGURATION 2");
    if (setups[4] !== 64'h21_0B_00_00_01_00_00_00) fail("A: SET_PROTOCOL boot, interface 1");
    if (setups[5] !== 64'h21_0A_00_00_01_00_00_00) fail("A: SET_IDLE 0, interface 1");
    if (nak_dev8 != 0) fail("A: the NAK was not met");
    tw(12000 * 60);
    if (n_polls < 5 || n_ep_bad != 0) begin $display("  %0d polls, %0d wrong endpoint", n_polls, n_ep_bad); fail("A: polls"); end
    if (poll_gap < 7 || poll_gap > 9) begin $display("  poll gap %0d ms", poll_gap); fail("A: poll interval 8 ms"); end
    if (n_rep != 0) fail("A: NAKs gave reports");
    rep_n = 1;                                          // 01 05 FB 00: button 1, dx 5, dy -5
    wait (rep_i == 1); tw(100);
    if (n_rep != 1 || r_btn !== 8'h01 || r_dx !== 8'sd5 || r_dy !== -8'sd5) begin
        $display("  %0d reports, btn %02x dx %0d dy %0d", n_rep, r_btn, r_dx, r_dy); fail("A: report 1");
    end
    lose_ack = 1; rep_n = 2;                            // 00 FE 02 00, sent twice with the same toggle
    wait (rep_i == 2); tw(12000 * 20);
    if (n_rep != 2 || r_dx !== -8'sd2 || r_dy !== 8'sd2) begin $display("  %0d reports", n_rep); fail("A: report 2 (once)"); end
    if (conerr) fail("A: conerr");
    $display("A done: mouse on interface 1 / EP 3, %0d polls, gap %0d ms, %0d reports", n_polls, poll_gap, n_rep);

    // ---- B: detach, mass storage
    attached = 0; t0 = $time;
    wait (typ == 0 || $time - t0 > 10_000_000);
    if (typ != 0) fail("B: detach not seen in 10 ms");
    $display("B: detach seen after %0d us", ($time - t0) / 1000);
    tw(12000 * 20);
    mode = 1; load_cfg; nsetup = 0; n_polls = 0;
    attached = 1; tw(12000 * 400);
    if (typ != 0 || !conerr || n_polls != 0) begin $display("  typ %0d conerr %0d polls %0d requests %0d", typ, conerr, n_polls, nsetup); fail("B: mass storage"); end
    else $display("B done: mass storage unsupported (%0d requests)", nsetup);

    // ---- C: detach, full speed
    detach; tw(12000 * 20);
    fs = 1; n_pkts = 0; attached = 1; tw(12000 * 300);
    if (typ != 0 || !conerr || n_pkts != 0) begin $display("  typ %0d conerr %0d packets %0d", typ, conerr, n_pkts); fail("C: full speed"); end
    else $display("C done: full speed: not used, nothing sent");

    // ---- D: silent device, then a keyboard
    detach; fs = 0; tw(12000 * 20);
    mode = 2; load_cfg; nsetup = 0; n_polls = 0; rep_i = 0; rep_n = 0; ep_int = 1;
    attached = 1; tw(12000 * 400);
    if (typ != 0) fail("D: silent device has a type");
    mode = 3; load_cfg;
    rep_q[0] = 32'h00_04_00_00; rep_n = 1;              // keyboard: A pressed (byte 2)
    t0 = $time;
    wait (typ != 0 || $time - t0 > 1_500_000_000);
    if (typ !== 2'd1) fail("D: keyboard not enumerated");
    wait (rep_i == 1 || $time - t0 > 1_600_000_000); tw(100);
    if (r_k1 !== 8'h04) fail("D: keyboard report");
    $display("D done: silent device, then keyboard after %0d ms, key %02x", ($time - t0) / 1000000, r_k1);

    if (errors == 0) $display("RESULT: PASS"); else $display("RESULT: FAIL (%0d)", errors);
    $finish;
end

endmodule
